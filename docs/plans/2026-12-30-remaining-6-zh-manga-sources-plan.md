# 补齐剩余 6 个中文漫画源（157/157 全覆盖）架构设计与并行施工计划（2026-12-30）

> **任务属性**：Item 85 Wave 0 深度源码调研、宿主底座最小扩展设计与多 Worker 零重叠并行施工规划（本轮仅落盘规划文档，业务代码与 `pubspec.*` 零改动）。
> **依据基线**：Cadence 主仓 [AGENTS.md](../../AGENTS.md)、[LESSONS.md](../../LESSONS.md)、[REVIEW.md](../../REVIEW.md)、[架构不变量](../architecture/invariants.md)、[Extension Spec v2](../architecture/subsystems/extension-spec-v2.md)、[测试规范](../rules/test-standards.md)、[路线 B 全量中文漫画源施工计划](./2026-12-28-route-b-chinese-manga-sources-plan.md)；一手上游源码 `keiyoushi/extensions-source@b7e8d357b1ede708f592bac9c6256c49302af900` 与对应 `index.pb`；当前已发布中文扩展基线（151 中文漫画源 + 33 中文影视源，0 非中文源）。

- **目标与验收标准**：
  1. **全量 157/157 中文漫画源零缺口**：将 v0.5.0 阶段因二进制传输、远程 ZIP 归档解包与凭据/签名协议暂未入库的 **6 个中文漫画源**（`picacomic`、`jinmantiantang`、`Manga Million` ×3 变体、`PandaChaika`）全部纳入 `tools/zh-manga-sources/` 手写维护体系，使 `niancapy/cadence-extensions` 精确达到 **157/157 中文漫画源 + 33 中文影视源（零变更） + 0 非中文源**；
  2. **宿主底座最小向后兼容扩展（零新增 `pub.dev` 依赖）**：在保持 `schemaVersion: 2`、Go 服务端 `protocol.v1.json` 零修改、现网 v1/v2/`guoapp` 插件零破坏的前提下，补齐：
     - 受控二进制 HTTP 桥接（`responseType: "base64"` / `getBytes` / `postBytes` + 公共 SSRF 守卫）；
     - 纯 Dart 安全 ZIP/ZIP64 内核与远程 Range 优先、受控分区缓存降级的**按页懒解包**管线（`cadence.archive.listZipEntries` + `ComicPage.archiveEntry`）；
     - 生产级零依赖 OS 密文偏好存储（`MethodChannel('cadence/secret_box')`：Android KeyStore / Windows DPAPI / macOS Keychain），解除 `picacomic` / `jinmantiantang` 等账号源在真机无法保存密码的阻塞；
     - `PluginRepositoryService` 单所有权撤权/卸载/关闭 NSFW 时同步清理 `cadence.storage` 会话令牌与 `PluginArchiveCache` 归档缓存分区；
  3. **严守安全与 18+ 合规红线**：`picacomic`、`jinmantiantang`、`pandachaika` 全部 `nsfw: true` 且冷启默认隐藏；绝不将密码、Token、Cookie、直链、解密密钥或 `archiveEntry` 写入房间同步消息、历史、书签或日志；`make verify`、`flutter build apk --release`、`flutter build windows --release` 与独立 `REVIEW.md` 终审全绿；
  4. **不碰范围**：不改 Go 服务端协议与视频播放器内核，不引入新 `pub.dev` / Gradle / NuGet 外部依赖，不改动 33 个中文影视源（SHA-256 逐字节保持一致），不引入非中文漫画源，不绕过商业付费 DRM 或反爬验证码。
- **当前状态**：分支 `plan-remaining-6-zh-sources`（Wave 0 规划完成，仅新增本计划文档，业务代码零改动）。

## 总进度
- [x] Wave 0：逐行核对 6 个目标源上游 Kotlin 一手源码与 `index.pb` 元数据、审查 Cadence 现有宿主底座与隐性缺口、产出零重叠多 Worker 施工计划
- [ ] Wave 1：宿主底座最小扩展与校验器升级（4 条零重叠 Track：1A 二进制 HTTP 与 SSRF 守卫、1B 纯 Dart 安全 ZIP 内核与按页懒解包服务、1C OS 密文存储 `cadence/secret_box` 与模型契约、1D Node 校验器与测试宿主扩展）
- [ ] Wave 2：运行时/预加载/撤权接线、6 个中文源手写实现与 UI 合规回归（4 条零重叠 Track：2A 运行时/仓服务/阅读器接线、2B `picacomic` + `jinmantiantang`、2C `Manga Million` ×3 + `PandaChaika`、2D UI 密文交互回归与规范文档同步）
- [ ] Wave 3：157/157 全量构建验证、真实宿主首图/离线回归、独立 `REVIEW.md` 终审与双仓发布收口

## 已排除的死路 / 关键发现（基于一手源码与仓内实查）
- **实查发现 1（关键阻塞修复）：生产环境 `PluginSourceSettingsStore` 目前未接入 `encrypt`/`decrypt`**：[plugin_repository_service.dart](../../client/lib/core/plugin/plugin_repository_service.dart) 的 `_DeferredSettings` 与 [main.dart](../../client/lib/main.dart) 构造默认 `PluginSourceSettingsStore` 时未传入加解密回调，导致用户在真机 [source_settings_sheet.dart](../../client/lib/features/plugins/widgets/source_settings_sheet.dart) 保存任意 `type: "secret"` 字段（如 `picacomic` / `jinmantiantang` 密码）都会抛出 `Secret storage unavailable`。本方案在 Wave 1 Track 1C 引入零外部依赖的极薄 `MethodChannel('cadence/secret_box')`（Android KeyStore AES-GCM / Windows DPAPI `CryptProtectData` / macOS Keychain），从根上解决密文持久化。
- **实查发现 2（合规缺口修复）：`PluginRepositoryService` 撤权清理链当前未清理 `cadence.storage` 分区**：[js_plugin_runtime.dart](../../client/lib/core/plugin/js_plugin_runtime.dart) 将 `cadence.storage` 存在 `jsonEncode([repoUrl, pluginId, key])` 键下，而 `_revokeAdultSourcesSerialized` / `_clearSource` 目前只清 `cookieJar`、`rateLimiter` 与 `settingsStore`。若 `picacomic` / `jinmantiantang` 在 `cadence.storage` 中缓存登录 Token，关闭 18+ 开关后会出现令牌残留。本方案将其纳入统一单所有权清理链，并同步清理新增的 `PluginArchiveCache` 分区。
- **实查发现 3：`PandaChaika` 上游并非全包下载再解包，而是 HTTP `Range` 远程目录读取 + 单页 `Range` 懒解包**：核查 `src/all/pandachaika/PandaChaika.kt` 与 `core/src/main/kotlin/keiyoushi/zip/RemoteZip.kt` 确认，上游通过一次尾部 `Range: bytes=-65558` 定位 EOCD/CD，再按页 `Range` 精确提取单个 ZIP 条目，彻底避免为看第 1 页去下载数百 MB 整包。Cadence 采用「Range 优先 + 服务端不支持 206 时受控落盘分区缓存并按页 `RandomAccessFile` 懒解包」双轨策略，既省流量又防 OOM。
- **实查发现 4：`picacomic` 与 `jinmantiantang` 所需全部加密与图像反混淆原语在宿主中已 100% 具备**：
  - `picacomic` 的 HMAC-SHA256 签名可直接复用现有 `cadence.crypto.hmacSha256`；
  - `jinmantiantang` 的 MD5 Token + AES-256-ECB（PKCS#7）响应解密可直接复用现有 `cadence.crypto.md5` + `cadence.crypto.aesDecrypt`（注意 JS 需先清除密文 Base64 空白以通过严格校验）；
  - `jinmantiantang` 的条带倒序反混淆公式（`aid >= 220980` 三档分段）与现有 [plugin_image_transform.dart](../../client/lib/core/plugin/plugin_image_transform.dart) 的 `reverseVerticalStrips`（`remainderMode: "firstDest"`, `skipGif: true`）**逐像素数学等价**，零新增图像算子；
  - `Manga Million` 的页图 `AES-CBC`（hex `key` + hex `iv` + PKCS#7）可直接复用现有 `imageTransform.aesDecrypt`，且绝不把 `#key:iv` 拼入 URL fragment。
- **实查发现 5：不要把 `archive` 传递依赖直接 import 进 `client/lib/`**：[client/pubspec.yaml](../../client/pubspec.yaml) 未直接声明 `archive`（[client/pubspec.lock](../../client/pubspec.lock) 中仅作为传递依赖存在）。仓内已有历经两轮安全审阅加固的纯 Dart ZIP 解析器 [guoapp_zip_reader.dart](../../client/lib/core/plugin/guoapp_zip_reader.dart)（基于 `dart:io` `ZLibDecoder(raw: true)`），抽取泛化为 `plugin_zip_core.dart` 并补充 ZIP64 只读元数据支持，即可零新依赖满足全部安全边界。
- **实查发现 6：`picacomic` 的 `ChannelDns` 裸 IP 劫持不移植进宿主**：上游 `ChannelDns.kt` 通过明文 `http://68.183.234.72/init` 拉取裸 IP 并覆盖 OkHttp DNS 解析，在跨端宿主中既存在明文 HTTP 篡改/SSRF 风险，又会破坏系统代理与 TLS SNI 校验。Cadence 改为直连 `https://picaapi.picacomic.com` 并透传 `app-channel` 偏好头（`"1"` / `"2"`），由系统 DNS 与用户代理路由，兼顾安全与分流语义。

---

## 一、6 个未入库中文漫画源完整技术清册与上游协议对照表

### 1.1 精确身份对账（151 → 157，0 非中文源，33 中文影视源零变化）

经与 `index.pb`（`b7e8d357b1ed`）、[cli.mjs](../../tools/keiyoushi-converter/cli.mjs) 的 ID 生成规则（单源 `kei.<lang>.<slug>`、多源 `kei.<lang>.<slug>.<sourceId>`）、[build.mjs](../../tools/zh-manga-sources/build.mjs) 及现有 151 个中文漫画源清单逐项对账，6 个待入库源的唯一精确身份如下：

| # | 精确 Plugin ID | 手写文件名（`tools/zh-manga-sources/sources/`） | 中文名 / 源名 | 上游包路径与 `sourceId` | 语言代码 (`lang`) | NSFW / 分级 | `baseUrl` 与镜像/设置 |
| ---: | --- | --- | --- | --- | --- | --- | --- |
| 1 | `kei.zh.picacomic` | `b4-picacomic.js` | 哔咔漫画 | `src/zh/picacomic`<br>`eu.kanade.tachiyomi.extension.zh.picacomic`<br>`sourceId: "5768337869316468367"`（v1.6.15） | `zh` | `nsfw: true`<br>`contentWarning: "nsfw"` | `baseUrl`: `https://manhuabika.com`<br>API: `https://picaapi.picacomic.com`<br>需 `SourceSettingsSheet`（账号/密码/画质/分流/屏蔽词） |
| 2 | `kei.zh.jinmantiantang` | `b4-jinmantiantang.js` | 禁漫天堂 | `src/zh/jinmantiantang`<br>`eu.kanade.tachiyomi.extension.zh.jinmantiantang`<br>`sourceId: "6286738698187452081"`（v1.6.66） | `zh` | `nsfw: true`<br>`contentWarning: "nsfw"` | `baseUrl`: `https://18comic.vip`<br>`mirrors`: `18comic.ink`、`jmcomic-zzz.one`、`jmcomic-zzz.org`<br>需 `SourceSettingsSheet`（自动 `_mirror` + API 节点/账号/密码/屏蔽词） |
| 3 | `kei.zh-tw.mangamillion.5892305961700928875` | `b4-mangamillion-tw.js` | Manga Million | `src/all/mangamillion`<br>`eu.kanade.tachiyomi.extension.all.mangamillion`<br>`sourceId: "5892305961700928875"`（v1.6.3） | `zh-TW` | `nsfw: false`<br>`contentWarning: "safe"` | `baseUrl`: `https://mangamillion.shueisha.co.jp`<br>API: `https://api.mangamillion.shueisha.co.jp/api`<br>`service_language=en`, `translated_language=zh-TW`；无镜像/无必选设置 |
| 4 | `kei.zh-cn.mangamillion.1593100200301948195` | `b4-mangamillion-cn.js` | Manga Million | `src/all/mangamillion`<br>`eu.kanade.tachiyomi.extension.all.mangamillion`<br>`sourceId: "1593100200301948195"`（v1.6.3） | `zh-CN` | `nsfw: false`<br>`contentWarning: "safe"` | 同上；`service_language=zh-CN`, `translated_language=zh-CN`；无镜像/无必选设置 |
| 5 | `kei.zh-hk.mangamillion.4931345632004567033` | `b4-mangamillion-hk.js` | Manga Million | `src/all/mangamillion`<br>`eu.kanade.tachiyomi.extension.all.mangamillion`<br>`sourceId: "4931345632004567033"`（v1.6.3） | `zh-HK` | `nsfw: false`<br>`contentWarning: "safe"` | 同上；`service_language=en`, `translated_language=zh-HK`；无镜像/无必选设置 |
| 6 | `kei.zh.pandachaika.7139811400769884559` | `b4-pandachaika.js` | PandaChaika | `src/all/pandachaika`<br>`eu.kanade.tachiyomi.extension.all.pandachaika`<br>`sourceId: "7139811400769884559"`（v1.6.4） | `zh` | `nsfw: true`<br>`contentWarning: "nsfw"` | `baseUrl`: `https://panda.chaika.moe`<br>`tags=chinese`；无镜像/无必选设置 |

> **总量守恒校验**：现有 151 个中文漫画源（`src/zh/**` 94 源 + `src/all/**` 57 源，其中手写 76 源）+ 新增 6 源（`src/zh/**` +2、`src/all/**` +4，全手写 `b4-*.js`）= **157/157 中文漫画源**（手写 82 源 + 自动/模板 75 源）+ **33 中文影视源（SHA-256 零变动）** = `index.v2.json` 共 **190 条目**，0 非中文源。同时清零 [b3-responses.json](../../tools/zh-manga-sources/fixtures/b3-responses.json) 中的 4 项 `hostLimited` 并更新 [batch3.test.mjs](../../tools/zh-manga-sources/test/batch3.test.mjs) 断言为 `61/61`。

---

### 1.2 逐源深度协议与适配规范（核对一手 Kotlin 源码）

#### 1. `kei.zh.picacomic`（哔咔漫画，核对 `Picacomic.kt` / `Dto.kt` / `ChannelDns.kt`）
- **认证与签名头（精确对齐 `basicHeaders` + `picaHeaders` + `encrypt`）**：
  - 固定公共头：
    - `api-key`: `"C69BAF41DA5ABD1FFEDC6D2FEA56B"`
    - `app-channel`: `await cadence.prefs.get("appChannel") || "2"`（仅 `"1"` / `"2"`）
    - `app-version`: `"2.2.1.3.3.4"`、`app-uuid`: `"defaultUuid"`、`app-platform`: `"android"`、`app-build-version`: `"44"`
    - `User-Agent`: `"okhttp/3.8.1"`、`accept`: `"application/vnd.picacomic.com.v1+json"`
    - `image-quality`: `await cadence.prefs.get("imageQuality") || "original"`（`original` / `high` / `medium` / `low`）
    - `Content-Type`: `"application/json; charset=UTF-8"`（签名校验要求精确一致）
  - 动态签名头：
    - `time`: `String(Math.floor(Date.now() / 1000))`
    - `nonce`: 32 位随机 `[A-Za-z0-9]` 字符串（使用 `Math.random` 生成，非密钥材料）
    - `path`: `url.slice("https://picaapi.picacomic.com/".length)`（**保留完整 query string，无前导 `/`**）
    - `raw`: `(path + time + nonce + method + "C69BAF41DA5ABD1FFEDC6D2FEA56B").toLowerCase()`
    - `hmacKey`: `"~d}$Q7$eIni=V)9\\RK/P.RM4;9[7|@/CA}b~OW!3?EV`:<>M7pddUBL5n|0/*Cn"`
    - `signature`: `await cadence.crypto.hmacSha256(hmacKey, raw)`（64 位小写 hex）
    - `authorization`: 当前已签发 Bearer Token（仅非 `/auth/sign-in` 请求携带）
- **登录、Token 刷新与清理逻辑**：
  - 登录端点：`POST https://picaapi.picacomic.com/auth/sign-in`，JSON 正文 `{"email": username, "password": password}`；响应 `{ data: { token } }`。
  - 若 `username` 或 `password` 为空，抛出 `cadence.error("loginRequired", "请在图源设置中填写哔咔账号和密码")`（零发包）。
  - 有效 Token 暂存于 `cadence.storage`（键 `pica_token`，同源隔离）；任意业务 API 返回 `401` 时，立即清除旧 Token 并使用最新 `cadence.prefs` 重新登录 **1 次**再重试；重登仍失败时清空 `pica_token` 并抛出 `cadence.error("loginRequired", ...)`。
  - 用户在设置页清空/修改账号密码（通过记录非敏感指纹哈希或登录失败清理）、点击「清除站点数据」、卸载插件或关闭 18+ 开关时，宿主自动清空该源 `cadence.storage` 分区与密文偏好。
- **接口与数据映射**：
  - `getPopular(page)`：`GET /comics?page=<page>&s=dd` → `{ data: { comics: { page, pages, docs } } }`，按 `blockGenres`（逗号分隔）过滤分类/标签；
  - `getLatest(page)`：`GET /comics/random` → `{ data: { comics: [...] } }`（`hasNextPage: true`）；
  - `search(keyword, page)`：非空词走 `POST /comics/advanced-search?page=<page>`，正文 `{"keyword": keyword, "sort": "dd"}`；空词回退 `getPopular(page)`；
  - `getDetail(comicId)`：`GET /comics/<rawId>` + 分页拉取 `GET /comics/<rawId>/eps?page=1..N`（封顶 30 页防死循环），章节按 `order` 映射逻辑键 `ep_<order>`；
  - `getChapterPages(comicId, chapterId)`：分页拉取 `GET /comics/<rawId>/order/<order>/pages?page=1..N`（封顶 30 页），页图直链规范拼接 `${media.fileServer.replace(/\/+$/, '')}/static/${media.path.replace(/^\/+/, '')}`（校验合法 `https://` URL，图片请求头为空 `{}`）。
- **`SourceSettingsSheet` 偏好声明（5 项）**：
  - `username`（`text`，「用户名」）、`password`（`secret`，「密码」）、`imageQuality`（`select`：`original`/`high`/`medium`/`low`，默认 `original`）、`appChannel`（`select`：`2`/`1`，默认 `2`）、`blockGenres`（`text`，「屏蔽分类/标签（逗号分隔）」）。

#### 2. `kei.zh.jinmantiantang`（禁漫天堂 / JMComic，核对 `Jinmantiantang.kt` / `Dto.kt` / `ScrambledImageInterceptor.kt` / `Preferences.kt`）
- **API 域名发现、镜像与限流**：
  - 网站镜像（清单 `mirrors`，宿主自动合成 `_mirror` 下拉项）：`https://18comic.vip`、`https://18comic.ink`、`https://jmcomic-zzz.one`、`https://jmcomic-zzz.org`；封面 CDN 跟随所选镜像主机：`https://cdn-msp.<mirrorHost>/media/albums/<id>_3x4.jpg`。
  - 清单限流：`rateLimit: { permits: 3, periodMs: 2000 }`（精确对齐上游 `rateLimit(3, 2.seconds)`）。
  - API 节点：
    - 动态发现地址：`https://rup4a04-c02.tos-cn-hongkong.bytepluses.com/newsvr-2025.txt`（去 UTF-8 BOM `\uFEFF`，密钥 `md5("diosfjckwpqpdfjkvnqQjsik")` 做 AES-256-ECB PKCS#7 解密，解析 `{ Server: string[] }`，每个发现主机须通过合法公网域名正则校验防 SSRF）；
    - 内置兜底节点（`FALLBACK_SERVERS`）：`www.cdnhjk.net`、`www.cdnutc.cc`、`www.cdngwc.net`、`www.cdngwc.club`；
    - 故障转移：当当前节点发生传输错误、`503`（排除含 `Retry-After` 或 `cf-mitigated: challenge` 的响应）或 `comic_read` 返回空图片数组时，轮换至下一未试节点自动重试（最多切换 2 次），同时支持用户在源设置中手动指定 API 节点（`auto` 或任一固定节点）。
- **时间戳 MD5 Token + AES-256-ECB 响应解密**：
  - 常量：`APP_VERSION = "2.1.12"`，`TOKEN_SECRET = "185Hcomic3PAPP7R"`；
  - 请求头：
    - `Token`: `await cadence.crypto.md5(ts + "185Hcomic3PAPP7R")`（32 位小写 hex）
    - `Tokenparam`: `ts + ",2.1.12"`
    - 可选登录态：已配置账号密码并登录成功时附带 `Authorization: Bearer <jwttoken>`（且 `PluginCookieJar` 自动维护 `AVS` 会话 Cookie）；
  - Query 固定附带 `lang=CN`；
  - 响应解包：解析 `{ code, data, errorMsg }`，`code !== 200` 按状态映射（`401` → `loginRequired`，其他 → `parseError`）；若 `typeof data === "string"`，清洗空白字符（`data.replace(/\s+/g, '')`）后调用：
    ```js
    const aesKey = await cadence.crypto.md5(ts + '185Hcomic3PAPP7R'); // 32-byte UTF-8 ASCII hex
    const plain = await cadence.crypto.aesDecrypt({
      cipher: 'ECB', key: aesKey, keyEncoding: 'utf8', padding: 'pkcs7',
      ciphertext: cleanedBase64, inputEncoding: 'base64', outputEncoding: 'utf8',
    });
    ```
- **图片条带分割反混淆算法（精确公式与宿主原语对拍）**：
  - 跳过条件：URL 不含 `media/photos`、或含 `_3x4.jpg` 封面、或章节 `aid < 220980`；GIF 图片由宿主 `skipGif: true` 魔数嗅探原生透传保留动画。
  - 精确分段数计算公式（`aid` 为路径倒数第二段整数，`imgIndex` 为最后一段 `.` 前文件名）：
    - `aid < 220980`：不反混淆（省略 `imageTransform`）；
    - `220980 <= aid < 268850`：`rows = 10`；
    - `268850 <= aid < 421926`：`rows = 2 * ((await md5Hex(String(aid) + imgIndex)).charCodeAt(31) % 10) + 2`（集合 `{2,4,6,8,10,12,14,16,18,20}`）；
    - `aid >= 421926`：`rows = 2 * ((await md5Hex(String(aid) + imgIndex)).charCodeAt(31) % 8) + 2`（集合 `{2,4,6,8,10,12,14,16}`）。
  - 宿主原语复用确认：直接输出 `imageTransform: { type: "reverseVerticalStrips", count: rows, remainderMode: "firstDest", skipGif: true }`。经逐行对拍 `ScrambledImageInterceptor.decodeImage` 与 [plugin_image_transform.dart](../../client/lib/core/plugin/plugin_image_transform.dart#L369-L374)，切条高度、底条余数归属与倒序目标偏移 **100% 像素级等价，零新增原语**。
- **接口与偏好设置**：
  - `getPopular(page)`：`GET /categories/filter?page=<p>&c=0&o=mv&lang=CN`；
  - `getLatest(page)`：`GET /categories/filter?page=<p>&c=0&o=mr&lang=CN`；
  - `search(keyword, page)`：识别 `JM<digits>` / 纯数字直查 `/album?id=<id>&lang=CN`；其余走 `/search?search_query=<q>&o=mr&search_type=photos&page=<p>&lang=CN`（支持 `redirect_aid` 跳转与屏蔽词过滤）；
  - `getDetail(id)`：`GET /album?id=<id>&lang=CN`（无 `series` 生成单话「单章节」，有 `series` 反序并按 `第N话 <name>` 格式化，HTML 实体反编码）；
  - `getChapterPages(comicId, chapterId)`：`GET /comic_read?id=<chapterId>&express=&lang=CN`，逐页计算 `imageTransform`；
  - 登录（按需，公开浏览/阅读无需登录；仅当站点返回需登录或后续扩展收藏时按需 `POST /login` 标准 `multipart/form-data`）；
  - `SourceSettingsSheet` 偏好声明（4 项 + 自动 `_mirror`）：`apiNode`（`select`：自动发现 + 4 备用节点）、`username`（`text`）、`password`（`secret`）、`blockGenres`（`text`，空格分隔，忽略 `//` 后注释）。

#### 3. `Manga Million` 全部 3 个中文变体（核对 `MangaMillion.kt` / `Dto.kt` / `ImageInterceptor.kt`）
- **3 个变体精确映射**（共用 `install()`，依据 `globalThis.manifest.lang` 分发）：
  - `kei.zh-tw.mangamillion.5892305961700928875`：`lang = "zh-TW"`，`service_language = "en"`，`translated_language = "zh-TW"`；
  - `kei.zh-cn.mangamillion.1593100200301948195`：`lang = "zh-CN"`，`service_language = "zh-CN"`，`translated_language = "zh-CN"`；
  - `kei.zh-hk.mangamillion.4931345632004567033`：`lang = "zh-HK"`，`service_language = "en"`，`translated_language = "zh-HK"`。
- **匿名注册与认证流程**：
  - 首次请求（或业务 API 返回 `403` 时）调用 `POST https://api.mangamillion.shueisha.co.jp/api/register?service_language=<sl>`（空正文，`responseType: "base64"`），解码 `TokenResponse` 得到 `accessToken` 并缓存于 `cadence.storage`；
  - 所有 `/api/*` 请求附带 `Access-Token: <token>` 与 `Accept-Language: de-DE,de;q=0.9,en-US;q=0.8,en;q=0.7`；遇 `403` 刷新 1 次 Token 并重试。
- **全量 Protobuf Wire 协议对照（纯 GET / 空体 POST 请求，仅响应体为二进制 Protobuf）**：

| 接口 | HTTP 方法与路径 | Protobuf 顶层与嵌套 Field 号（`wireType`） | 业务语义 |
| --- | --- | --- | --- |
| 注册 Token | `POST /api/register?service_language=<sl>` | `TokenResponse`: `170`(LD) → `Token`: `1`(str `accessToken`) | 匿名换取 `Access-Token` |
| 热门 / 最新 | `GET /api/manga_list?service_language=<sl>&avif_enable=true` | `SeriesResponse`: `22`(LD) → `AllSeries`: `1`(rep LD `SeriesList`) → `1`(LD `Series`), `2`(rep str `languages`)<br>`Series`: `1`(varint `id`), `2`(str `cover`), `3`(str `name`), `7`(varint `views`), `9`(varint `uploadTime`) | 过滤 `languages.includes(lang)`；热门按 `views` 降序，最新按 `uploadTime` 降序 |
| 搜索 | `GET /api/search?service_language=<sl>&avif_enable=true&translated_language=<lang>&text=<q>` | `SearchResponse`: `20`(LD) → 同 `AllSeries` | 过滤 `languages.includes(lang)` |
| 作品详情 | `GET /api/title_detail?service_language=<sl>&avif_enable=true&original_title_id=<id>` | `DetailsResponse`: `50`(LD) → `DetailsEntry`: `1`(LD `Details`)<br>`Details`: `1`(str `cover`), `2`(str `name`), `3`(str `authorName`), `4`(rep LD `Tag`{`1`:varint `id`,`2`:str `name`}), `7`(str `summary`) | 与章节列表并行/顺序拉取组装 `ComicDetail` |
| 章节列表 | `GET /api/chapter_list?service_language=<sl>&avif_enable=true&original_title_id=<id>&translated_language=<lang>` | `ChapterResponse`: `60`(LD) → `ChapterEntry`: `2`(rep LD `ChapterGroup`) → `2`(rep LD `ChapterList`)<br>`ChapterList`: `1`(str `chapterNumber`), `2`(str `chapterName`), `3`(opt varint `id`) | 过滤 `id != null`（不可读章节跳过），按上游顺序反序输出 |
| 章节页表 | `GET /api/viewer?service_language=<sl>&avif_enable=true&translated_chapter_id=<cid>&quality=middle` | `ViewerResponse`: `70`(LD) → `Viewer`: `1`(rep LD `PageList`{`1`:str `imageUrl`}), `7`(str hex `key`), `8`(str hex `iv`) | 逐页返回 `url` + `imageTransform` |

- **纯 JS Protobuf 解码模块方案**：
  - 全部 6 个响应仅需 **Protobuf Wire Reader**（无需编码器、无需 `.proto` 运行时编译、零 `eval`）：在 `install()` 内联 ~70 行纯 JS 解码器（标准 Base64 → `Uint8Array` + UTF-8 解码 + `varint`/`fixed64`/`length-delimited`/`fixed32` 跳过与字段读取，使用 `BigInt` 精确读取 64-bit `views`/`uploadTime` 排序不丢精度，限制嵌套深度 ≤ 8 防恶意载荷栈溢出）。
- **图片拉取与解密**：
  - 宿主现有 `imageTransform` 已原生支持 `AES-CBC` hex 密钥/IV + PKCS#7 解密，直接输出：
    ```json
    {
      "index": 0,
      "url": "https://cdn.example/.../page.avif",
      "httpHeaders": {},
      "imageTransform": {
        "type": "aesDecrypt", "cipher": "CBC",
        "key": "<viewer.key>", "keyEncoding": "hex",
        "iv": "<viewer.iv>", "ivEncoding": "hex",
        "padding": "pkcs7"
      }
    }
    ```
  - **严禁**复刻上游 `imageUrl + "#key:iv"` 写法，确保密钥永不进入 URL 或日志。

#### 4. `kei.zh.pandachaika.7139811400769884559`（PandaChaika，核对 `PandaChaika.kt` / `Dto.kt` / `RemoteZip.kt` / `Zip.kt`）
- **目录 / 搜索 / 详情（纯标准 JSON API）**：
  - 热门：`GET https://panda.chaika.moe/search/?tags=chinese&sort=rating&apply=&json=&page=<p>`
  - 最新：`GET https://panda.chaika.moe/search/?tags=chinese&sort=public_date&apply=&json=&page=<p>`
  - 搜索：
    - 默认关键词：`GET https://panda.chaika.moe/search/?title=<q>&tags=chinese&filecount_from=1&filecount_to=9999&reason=&uploader=&page=<p>&apply=&json=`
    - 兼容前缀直搜：`id:<num>`（先查 `/api?archive=<id>` 再通过 `qsearch` 精确定位）、`ehentai:`、`fakku:`、`source:`
    - 响应：`{ archives: [{ id, title, title_jpn, thumbnail, posted, public_date, filecount, filesize, tags, uploader }], has_next }`
  - 详情与单章节：`GET https://panda.chaika.moe/api?archive=<id>` → `{ download, posted, title }`；提取 `archivePath = archive.download.split("/download/")[0]`，编码确定性逻辑键 `chapter_id = k1:<base64url(archivePath)>`（严守防 SSRF 相对路径校验，仅允许 `/archive/...`）。
- **ZIP/CBZ 归档与按页懒解包接入**：
  - `getChapterPages(comicId, chapterId)` 拼接归档下载地址 `archiveUrl = baseUrl + archivePath + "/download/"`，调用宿主新增原语：
    ```js
    const entries = await cadence.archive.listZipEntries({ url: archiveUrl, headers: {} });
    ```
  - 宿主在 Dart 层优先通过 HTTP `Range: bytes=-65558` 读取远程 ZIP EOCD/Central Directory（不下载整包），过滤仅保留受支持图片后缀并按大小写不敏感字典序排序返回条目元数据；
  - `getChapterPages` 返回标准静态长度页表，每页携带 `url: archiveUrl` 与本机只读 `archiveEntry` 描述符：
    ```json
    {
      "index": 0,
      "url": "https://panda.chaika.moe/archive/12345/download/",
      "httpHeaders": {},
      "archiveEntry": {
        "name": "001.jpg",
        "offset": 0,
        "compressedSize": 182340,
        "uncompressedSize": 182340,
        "method": 0,
        "crc32": 305419896,
        "lfhAllowance": 560
      }
    }
    ```
  - 阅读器 [comic_image_preloader.dart](../../client/lib/core/comic/comic_image_preloader.dart) 仅对当前可见页及前瞻窗口（`_window`）触发按页懒解包，翻页滑出窗口立即取消在途请求，单页解压后直接复用现有 `decodeAndTransformPluginImage` 与按 `(repoUrl, pluginId)` 分区隔离的三级缓存！

---

## 二、宿主底座最小扩展设计与安全不变量

> **总原则**：**零新增 `pub.dev` 依赖**、**`schemaVersion` 保持 `2` 零破坏**、**Go 服务端 `protocol.v1.json` 零修改**、**v1/v2/`guoapp` 插件 100% 向后兼容**。

### 2.1 现有能力核对与最小增量清单

| 能力域 | 现有实现位置 | 本轮核查结论 | 最小增量设计 |
| --- | --- | --- | --- |
| 加密原语（MD5 / HMAC-SHA256 / AES-ECB / AES-CBC） | [plugin_crypto.dart](../../client/lib/core/plugin/plugin_crypto.dart)、[js_plugin_runtime.dart](../../client/lib/core/plugin/js_plugin_runtime.dart) | **100% 完备**（已满足 `picacomic`、`jinmantiantang`） | **0 改动** |
| 图像变换原语（`reverseVerticalStrips` / `aesDecrypt`） | [plugin_image_transform.dart](../../client/lib/core/plugin/plugin_image_transform.dart) | **100% 完备**（已逐像素等价满足 `jinmantiantang` 与 `mangamillion`） | **0 改动** |
| 二进制 HTTP 桥接 | [plugin_http.dart](../../client/lib/core/plugin/plugin_http.dart)、[js_plugin_runtime.dart](../../client/lib/core/plugin/js_plugin_runtime.dart) | **缺失**：当前 `pluginRequest` 强制 `utf8.decode(bytes)` 破坏 Protobuf | `http.request` 新增可选 `responseType: "text" \| "base64"` 与 `bodyEncoding: "utf8" \| "base64"` + 简写 `getBytes`/`postBytes` + 公共 SSRF 守卫 |
| ZIP/CBZ 远程 Range 与按页懒解包 | [guoapp_zip_reader.dart](../../client/lib/core/plugin/guoapp_zip_reader.dart)（仅支持本地完整 8 MiB 模块包）、[comic_image_preloader.dart](../../client/lib/core/comic/comic_image_preloader.dart) | **缺失**：无远程 Range ZIP 目录读取、无单页懒解包与 `archiveEntry` 管线 | 抽取 `plugin_zip_core.dart`（含只读 ZIP64）+ 新增 `plugin_archive_service.dart` + 暴露 `cadence.archive.listZipEntries` + `ComicPage.archiveEntry` 接入预加载管线 |
| 密文偏好真机存储（`type: "secret"`） | [plugin_source_settings_store.dart](../../client/lib/core/plugin/plugin_source_settings_store.dart)、[plugin_repository_service.dart](../../client/lib/core/plugin/plugin_repository_service.dart) | **生产缺口**：`_DeferredSettings` 未注入 `encrypt`/`decrypt` 导致真机无法存密码 | 新增零 `pub.dev` 依赖的原生 `MethodChannel('cadence/secret_box')`（Android KeyStore / Windows DPAPI / macOS Keychain），注入 `PluginRepositoryService` |
| 撤权与 18+ 关闭清理链 | [plugin_repository_service.dart](../../client/lib/core/plugin/plugin_repository_service.dart) | **隐私缺口**：未清理 `cadence.storage` 分区；需同步清理新归档缓存分区 | `_revokeAdultSourcesSerialized` / `_clearSource` / `clearSourceCookies` 统一清理 `cadence.storage` 与 `PluginArchiveCache` 对应分区 |
| Node 插件校验器与夹具宿主 | [verifier.mjs](../../tools/keiyoushi-converter/lib/verifier.mjs)、[host.mjs](../../tools/keiyoushi-converter/test/fixtures/host.mjs) | 缺 `getBytes`/`postBytes`/`archive.listZipEntries` 存根与 `archiveEntry` 校验 | 同步补齐探针存根与 `validateArchiveEntry` |

---

### 2.2 精确 Dart / JS / Schema 签名契约

#### A. 二进制 HTTP 桥接与公共 SSRF 守卫

- **JS 侧契约（`globalThis.cadence.http`）**：
  ```ts
  interface HttpRequestOptions {
    url: string;
    method?: "GET" | "POST" | "HEAD";
    headers?: Record<string, string>;
    query?: Record<string, string | number | boolean>;
    body?: string | Record<string, unknown>;
    bodyEncoding?: "utf8" | "base64";        // 新增，默认 "utf8"；"base64" 时 body 须为标准 Base64 且解码 ≤ 2 MiB
    responseType?: "text" | "base64";        // 新增，默认 "text"；"base64" 跳过 UTF-8 解码，返回标准 Base64
    timeoutMs?: number;                      // 上限 15000 ms
    followRedirects?: boolean;               // 默认 true（最多 5 跳），跨源自动剥离私有头
  }
  interface HttpResponse {
    status: number;
    url: string;
    body: string;                            // responseType === "base64" 时为标准 Base64 字符串
    bodyEncoding?: "utf8" | "base64";        // responseType === "base64" 时固定为 "base64"
    byteLength?: number;                     // responseType === "base64" 时返回原始字节数
    headers: Record<string, string>;         // 小写键名（仍剥离 set-cookie / set-cookie2）
  }
  // 新增语义糖（完整透传上述安全管线）
  cadence.http.getBytes(url: string, options?: Omit<HttpRequestOptions, "url" | "method" | "responseType">): Promise<HttpResponse>;
  cadence.http.postBytes(url: string, body?: string | Record<string, unknown>, options?: Omit<HttpRequestOptions, "url" | "method" | "body" | "responseType">): Promise<HttpResponse>;
  ```
- **Dart 侧契约（`plugin_ssrf_guard.dart` + [plugin_http.dart](../../client/lib/core/plugin/plugin_http.dart)）**：
  - 抽取 [guoapp_network_guard.dart](../../client/lib/core/plugin/guoapp_network_guard.dart) 中的纯静态 SSRF 逻辑至 `PluginSsrfGuard`（`isPublicIpAddress`、`isBlockedHostname`、`rejectMalformedAuthority`、`verifyPublicUri(Uri, {hostLookup, allowLoopbackForTest})`），`GuoappNetworkGuard` 零改动委托复用。
  - `pluginRequest(...)` 完整复用现有 `_send`（`PluginCookieJar`、`PluginHostRateLimiter`、统一浏览器 UA/Accept、5 跳重定向 + 跨源去私有头、8 MiB 响应体上限）；当 `responseType == 'base64'` 或二进制/归档路径时，逐跳对初始 URL 与每次重定向目标执行 `PluginSsrfGuard.verifyPublicUri`（含 DNS Rebinding 校验，测试通过 `@visibleForTesting bool allowLoopbackForTest = false` 注入回环放行）。
  - 新增底层受控 Range 拉取函数 `pluginRangeBytes(...)`（专供 `PluginArchiveService` 使用，支持 `Range: bytes=<spec>`、强检公网 SSRF + 5 跳跨源去头 + 响应体上限，返回 `(status, contentRange, bytes)`）。

#### B. ZIP/CBZ 安全解包与按页懒提取管线

- **JS 侧契约（新增 `globalThis.cadence.archive`）**：
  ```ts
  interface ZipEntryDescriptor {
    name: string;              // 规范化安全相对路径（已校验无路径穿越、无控制字符、仅图片后缀）
    offset: number;            // Local File Header 绝对字节偏移 (>= 0)
    compressedSize: number;    // 压缩后字节数 (> 0, <= 16 MiB)
    uncompressedSize: number;  // 解压后字节数 (> 0, <= 16 MiB)
    method: 0 | 8;             // 0 = STORED, 8 = DEFLATE
    crc32: number;             // 无符号 32 位 CRC-32
    lfhAllowance: number;      // LFH 预留字节数（30 + nameLen + extraLen + 512，封顶 65536）
  }
  cadence.archive.listZipEntries(opts: {
    url: string;
    headers?: Record<string, string>;
    timeoutMs?: number;        // 上限 15000 ms
  }): Promise<ZipEntryDescriptor[]>;
  ```
- **Dart 模型扩展（仅本机阅读管线，严禁入同步消息/书签/历史/日志）**：
  - [plugin_models.dart](../../client/lib/core/plugin/plugin_models.dart) 的 `ComicPage` 与 [comic_models.dart](../../client/lib/core/comic/comic_models.dart) 的 `ComicPageSource` 增加可选不可变字段 `PluginArchiveEntry? archiveEntry`（含 `name`、`offset`、`compressedSize`、`uncompressedSize`、`method`、`crc32`、`lfhAllowance`，`fromJson` 严格校验类型、非负范围、安全路径与允许后缀，未知字段或空值直接抛 `FormatException('Invalid archive entry')`）。
  - [comic_disk_image_cache.dart](../../client/lib/core/comic/comic_disk_image_cache.dart) 的 `comicImageKey` 将 `archiveEntry` 元组纳入 `digest` 计算，彻底消除同归档 URL 下不同页键冲突。
- **按页懒解包执行路径（`PluginArchiveService`）**：
  ```mermaid
  flowchart LR
      JS["getChapterPages()<br/>cadence.archive.listZipEntries"] --> DIR["PluginArchiveService.listRemoteEntries<br/>优先 Range: bytes=-65558 (206)"]
      DIR -- "支持 206 Range" --> PAGES["返回页表<br/>url + archiveEntry[]"]
      DIR -- "忽略 Range 返回 200<br/>且 <= 128 MiB" --> CACHE["流式落盘至隔离分区<br/>PluginArchiveCache/&lt;partition&gt;/&lt;digest&gt;.zip"]
      CACHE --> PAGES
      PAGES --> PRE["ComicImagePreloader._decode<br/>仅对可见页+前瞻窗口按页懒提取"]
      PRE --> EXT["PluginArchiveService.extractPageBytes"]
      EXT -- "命中分区缓存" --> SEEK["RandomAccessFile 精确 seek(offset)<br/>流式单页解压 <= 16 MiB"]
      EXT -- "远程模式" --> RANGE["单页 Range 请求 (206)<br/>校验 LFH/CRC32 + 流式解压 <= 16 MiB"]
      SEEK --> IMG["decodeAndTransformPluginImage<br/>+ 三级缓存"]
      RANGE --> IMG
  ```
- **安全上限与防御矩阵（硬性不变量，测试必须逐项覆盖反例）**：

| 安全维度 | 强制上限 / 规则 | 防御目标与失败语义 |
| --- | --- | --- |
| **依赖约束** | 纯 Dart + `dart:io` `ZLibDecoder(raw: true)`（抽取自 [guoapp_zip_reader.dart](../../client/lib/core/plugin/guoapp_zip_reader.dart)） | 零新增 `pub.dev` 依赖 |
| **远端归档整包降级上限** | 单归档 `<= 128 MiB`；全局 `PluginArchiveCache` 上限 `<= 256 MiB`（LRU 驱逐） | 防止无 Range 支持的超大归档打满磁盘 |
| **Central Directory 上限** | 单次目录读取 `<= 4 MiB`；单归档最大条目数 `<= 2048` | 防止畸形超大 CD 耗尽内存 |
| **单页解压上限（防 Zip-Bomb）** | `compressedSize <= 16 MiB`、`uncompressedSize <= 16 MiB`；`ZLibDecoder` 按 16 KiB 分块流式累加超 `16 MiB` 立即中止；且验证 DEFLATE 结束边界与 `output.length == uncompressedSize` | 杜绝高压缩比 Zip-Bomb 爆内存与截断流静默通过 |
| **单章累计提取安全预算** | 单归档目录声明的允许图片总解压字节 `<= 512 MiB`（且任何时刻仅按页懒解压，绝不整章展开） | 防止海量假条目归档资源耗尽 |
| **路径与文件类型白名单** | 拒绝空路径、控制字符 `0x00–0x1F/0x7F`、`\`、前导 `/`、盘符 `C:`、`.`/`..`、重复规范化路径；跳过目录与 `__MACOSX/`；**仅允许** `.jpg`/`.jpeg`/`.png`/`.webp`/`.gif`/`.avif`/`.bmp` | 杜绝 Zip-Slip 路径穿越与非图片载荷 |
| **ZIP 结构完整性** | 拒绝多卷归档、加密条目（`flags & 0x0001` / `0x0040`）、Unix 符号链接（`0xA000`）、非 `0/8` 压缩方式；强制 LFH 签名、方法、加密位、bit 3 对称性与文件名一致，强制核验解压后 CRC-32 | 杜绝伪造 LFH、混淆加密项与损坏载荷 |
| **网络与 SSRF 护栏** | 强制 `PluginSsrfGuard.verifyPublicUri`（每跳）、最多 5 跳重定向、跨源剥离私有头、复用 `PluginCookieJar` 与 `PluginHostRateLimiter` | 防止恶意插件诱导读内网/环回归档 |
| **缓存分区与 18+ 清理** | 目录 `<systemTemp>/cadence-archive-<rand>/<sha256([repoUrl, pluginId])>/`；关闭 18+（`showNsfw: true -> false`）、卸载插件、退订仓库、点击「清除站点数据」或 `dispose()` 时立即同步彻底删除对应分区 | 严格满足 18+ 零残留与跨源隔离红线 |

#### C. 生产级 OS 密文偏好存储（`cadence/secret_box`）

- **架构设计（零 `pub.dev` 依赖，复用既有 `MethodChannel` 范式）**：
  - Dart 桥接 `client/lib/core/platform/secret_box_bridge.dart`：`Future<String> seal(String plaintext)`、`Future<String> unseal(String sealed)`（前缀版本 `v1:<base64>`），对异常统一收敛为脱敏 `StateError('Secret storage failed')`（绝不把明文/密文写入异常或日志）；
  - **Android**（`SecretBoxHandler.kt`）：使用系统 `AndroidKeyStore` 生成持久化非导出 AES-256-GCM 密钥（alias `cadence_plugin_secret_box_v1`，零 Gradle 依赖），随机 12 字节 IV，输出 `iv || ciphertext || tag`；
  - **Windows**（`secret_box_channel.cpp`）：调用 Win32 系统 DPAPI `CryptProtectData` / `CryptUnprotectData`（`CRYPTPROTECT_UI_FORBIDDEN` + 固定应用熵，仅链接系统 `Crypt32.lib`，零 NuGet 依赖）；
  - **macOS**（`SecretBoxChannel.swift`）：使用系统 Keychain（`SecItemCopyMatching` / `SecItemAdd`）存储 32 字节随机主密钥 + `CryptoKit` `AES.GCM.seal/open`（零 CocoaPods 依赖）；
  - **Linux / 无头测试**：`PluginSourceSettingsStore` 构造函数继续支持测试注入 `encrypt`/`decrypt`；若运行在无原生通道平台，优雅抛出 `Secret storage unavailable` 并由 [source_settings_sheet.dart](../../client/lib/features/plugins/widgets/source_settings_sheet.dart) 显示受控中文提示。
  - **生产接线**：[plugin_repository_service.dart](../../client/lib/core/plugin/plugin_repository_service.dart) 的 `_DeferredSettings` 与 [main.dart](../../client/lib/main.dart) 注入 `SecretBoxBridge` 的 `seal`/`unseal` 回调，使 `picacomic`、`jinmantiantang` 及既有 `zaimanhua`/`noyacg` 等账号源的密码设置在真机立即可用。

#### D. 撤权清理单所有权扩展（严守 [LESSONS.md](../../LESSONS.md) Item 80 R1–R4）

在 [plugin_repository_service.dart](../../client/lib/core/plugin/plugin_repository_service.dart) 中保持 Service 单所有权清理顺序，补齐两处遗漏：
1. 新增 `_clearPluginStorage(PluginManifest source)`：扫描 `_storage.getKeys()` 中以 `"[${jsonEncode(source.repoUrl)},${jsonEncode(source.id)},"` 开头的全部键并删除（清空 `picacomic`/`jinmantiantang`/`mangamillion` 缓存在 `cadence.storage` 中的登录 Token）；
2. 在 `_clearNetwork(source)` / `_clearSource(source)` / `_revokeAdultSourcesSerialized()` / `clearSourceCookies(manifest)` 中一并执行 `_clearPluginStorage(source)` 与 `archiveService.clearSourcePartition(source.repoUrl, source.id)`，同时在 `main.dart` 的 `onClearSourceCache` 中联动清理归档缓存分区；继续遵守「先登记真实操作 Future 再通知监听者、不在 `finally` 无条件吞错」的并发撤权规则。

---

## 三、零重叠多 Worker 并行施工蓝图

> **并发纪律**：每波次最多 4 条并行 Track，同波次内**独占修改文件清单 100% 零重叠**；每条 Track 必须遵守「先写失败测试（红灯）→ 最小实现（绿灯）→ 实跑定向与全量校验」纪律；跨 Wave 合流后必跑完整门禁再开下一 Wave。

### 3.1 Wave 1：宿主底座最小扩展与校验器升级（4 条零重叠并行 Track）

| Track | 推荐 Agent | 核心职责 | 独占修改/新增文件清单 | 前置契约与接口冻结 | 验收测试命令（先红后绿） |
| --- | --- | --- | --- | --- | --- |
| **1A** | `codex` | 抽取 `PluginSsrfGuard` + `plugin_http.dart` 二进制传输（`responseType: "base64"`, `bodyEncoding: "base64"`）与受控 `pluginRangeBytes` | `client/lib/core/plugin/plugin_ssrf_guard.dart`（新增）<br>[guoapp_network_guard.dart](../../client/lib/core/plugin/guoapp_network_guard.dart)<br>[plugin_http.dart](../../client/lib/core/plugin/plugin_http.dart)<br>`client/test/core/plugin/plugin_http_binary_test.dart`（新增） | 不改动 `pluginRequest` 默认文本行为；二进制与 Range 请求复用 `_send` 全套 CookieJar/限流/UA/5跳跨源去头 + 叠加 `PluginSsrfGuard`（暴露 `@visibleForTesting allowLoopbackForTest`） | `flutter test --no-pub test/core/plugin/plugin_http_binary_test.dart test/core/plugin/plugin_http_v21_test.dart test/core/plugin/guoapp_network_guard_test.dart` |
| **1B** | `codex` | 抽取纯 Dart 安全 ZIP/ZIP64 内核 `plugin_zip_core.dart` + 实现 `PluginArchiveService`（Range 目录解析 + Range/分区缓存按页懒解包 + 全套安全上限） | `client/lib/core/plugin/plugin_zip_core.dart`（新增）<br>[guoapp_zip_reader.dart](../../client/lib/core/plugin/guoapp_zip_reader.dart)<br>`client/lib/core/plugin/plugin_archive_service.dart`（新增）<br>`client/test/core/plugin/plugin_archive_service_test.dart`（新增） | `PluginArchiveService` 通过构造函数注入 `RangeFetcher` 函数（Wave 2A 再接 `pluginRangeBytes`），从而与 Track 1A **零文件耦合**并行开发；`GuoappZipReader` 外部 API 与既有回归 100% 不变 | `flutter test --no-pub test/core/plugin/plugin_archive_service_test.dart test/core/plugin/guoapp_models_and_zip_test.dart test/core/plugin/guoapp_review_r1_regressions_test.dart` |
| **1C** | `codex` | 零依赖原生 `cadence/secret_box`（Android KeyStore / Windows DPAPI / macOS Keychain）+ `ComicPage`/`ComicPageSource` 扩展可选 `archiveEntry` 模型 | `client/lib/core/platform/secret_box_bridge.dart`（新增）<br>`client/android/app/src/main/kotlin/dev/cadence/cadence_client/SecretBoxHandler.kt`（新增）<br>[MainActivity.kt](../../client/android/app/src/main/kotlin/dev/cadence/cadence_client/MainActivity.kt)<br>`client/windows/runner/secret_box_channel.h`（新增）<br>`client/windows/runner/secret_box_channel.cpp`（新增）<br>[flutter_window.cpp](../../client/windows/runner/flutter_window.cpp)<br>[client/windows/runner/CMakeLists.txt](../../client/windows/runner/CMakeLists.txt)<br>`client/macos/Runner/SecretBoxChannel.swift`（新增）<br>[MainFlutterWindow.swift](../../client/macos/Runner/MainFlutterWindow.swift)<br>[plugin_models.dart](../../client/lib/core/plugin/plugin_models.dart)<br>[comic_models.dart](../../client/lib/core/comic/comic_models.dart)<br>`client/test/core/platform/secret_box_bridge_test.dart`（新增）<br>`client/test/core/plugin/plugin_models_archive_test.dart`（新增） | `PluginArchiveEntry` 独立定义于 `plugin_models.dart` 并由 `comic_models.dart` 复用（与 1B 字段名对齐：`name`, `offset`, `compressedSize`, `uncompressedSize`, `method`, `crc32`, `lfhAllowance`）；原生 UTF-8 编码 | `flutter test --no-pub test/core/platform/secret_box_bridge_test.dart test/core/plugin/plugin_models_archive_test.dart test/core/plugin/plugin_models_v21_test.dart` + `flutter build apk --release` + `flutter build windows --release` |
| **1D** | `codex` | Node 插件校验器 `verifier.mjs` 与测试夹具宿主 `host.mjs` 升级（支持 `getBytes`/`postBytes`、`cadence.archive.listZipEntries` 存根与 `archiveEntry` 校验） | [tools/keiyoushi-converter/lib/verifier.mjs](../../tools/keiyoushi-converter/lib/verifier.mjs)<br>[tools/keiyoushi-converter/test/fixtures/host.mjs](../../tools/keiyoushi-converter/test/fixtures/host.mjs)<br>[tools/keiyoushi-converter/test/converter.test.mjs](../../tools/keiyoushi-converter/test/converter.test.mjs) | 严格对齐 1A/1B/1C 的字段名与上限校验；禁止任何破坏现有 151 漫画源与 33 影视源的变更 | `node --test tools/keiyoushi-converter/test/*.test.mjs tools/zh-manga-sources/test/*.test.mjs` |

> **Wave 1 合流门禁**：合并 1A–1D 后在根目录实跑 `make verify` + `flutter build apk --release`（JDK 21 + `GRADLE_OPTS=-Dorg.gradle.project.kotlin.incremental=false`）+ `flutter build windows --release`，确认 0 新增 `pub.dev` 依赖、0 既有测试回退。

---

### 3.2 Wave 2：宿主全链路接线 + 6 个中文漫画源手写实现 + UI 合规回归（4 条零重叠并行 Track）

| Track | 推荐 Agent | 核心职责 | 独占修改/新增文件清单 | 前置契约 | 验收测试命令（先红后绿） |
| --- | --- | --- | --- | --- | --- |
| **2A** | `codex` | QuickJS 桥接（`http.getBytes`/`postBytes`、`archive.listZipEntries`）、`PluginRepositoryService` 挂载 `SecretBoxBridge` + `PluginArchiveService` + 补齐 `cadence.storage`/归档分区撤权清理、`ComicImagePreloader` 与 `live_zh_manga_audit_test` 接入 `archiveEntry` 按页懒解包 | [js_plugin_runtime.dart](../../client/lib/core/plugin/js_plugin_runtime.dart)<br>[plugin_repository_service.dart](../../client/lib/core/plugin/plugin_repository_service.dart)<br>[comic_disk_image_cache.dart](../../client/lib/core/comic/comic_disk_image_cache.dart)<br>[comic_image_preloader.dart](../../client/lib/core/comic/comic_image_preloader.dart)<br>[comic_library.dart](../../client/lib/features/comic/comic_library.dart)<br>[main.dart](../../client/lib/main.dart)<br>[live_zh_manga_audit_test.dart](../../client/test/tools/live_zh_manga_audit_test.dart)<br>`client/test/core/plugin/remaining_6_host_wiring_test.dart`（新增） | 依赖 Wave 1 已合流全部接口；撤权清理严格遵循 Service 单所有权与并发重入规则（见 [LESSONS.md](../../LESSONS.md)） | `flutter test --no-pub test/core/plugin/remaining_6_host_wiring_test.dart test/core/plugin/extension_spec_v2_runtime_test.dart test/core/comic/comic_lazy_page_resolution_test.dart test/core/comic/comic_disk_image_cache_test.dart` |
| **2B** | `codex` | 手写实现 `kei.zh.picacomic`（哔咔漫画）与 `kei.zh.jinmantiantang`（禁漫天堂）+ 脱敏离线夹具与完整协议/向量单测 | `tools/zh-manga-sources/sources/b4-picacomic.js`（新增）<br>`tools/zh-manga-sources/sources/b4-jinmantiantang.js`（新增）<br>`tools/zh-manga-sources/fixtures/b4-picacomic.json`（新增）<br>`tools/zh-manga-sources/fixtures/b4-jinmantiantang.json`（新增）<br>`tools/zh-manga-sources/test/batch4-zh.test.mjs`（新增） | 遵循 Wave 1D 校验器规则；禁任何 `eval`/禁用全局名；夹具不含真实账号、Cookie、Token 或真实图片；硬编码断言 `picacomic` HMAC 签名向量与 `jinmantiantang` 三档 `aid` 分段数（`<220980`/`220980..268849`/`268850..421925`/`>=421926`） | `node --test tools/zh-manga-sources/test/batch4-zh.test.mjs tools/zh-manga-sources/test/zh-sources.test.mjs` |
| **2C** | `codex` | 手写实现 `Manga Million` 3 变体（含纯 JS Protobuf Wire Reader）与 `PandaChaika`（含远程 ZIP 目录与 `archiveEntry` 页表）+ 离线夹具、单测并清零 `batch3` 缺口 | `tools/zh-manga-sources/sources/b4-mangamillion-tw.js`（新增）<br>`tools/zh-manga-sources/sources/b4-mangamillion-cn.js`（新增）<br>`tools/zh-manga-sources/sources/b4-mangamillion-hk.js`（新增）<br>`tools/zh-manga-sources/sources/b4-pandachaika.js`（新增）<br>`tools/zh-manga-sources/fixtures/b4-mangamillion.json`（新增）<br>`tools/zh-manga-sources/fixtures/b4-pandachaika.json`（新增）<br>`tools/zh-manga-sources/test/batch4-all.test.mjs`（新增）<br>[tools/zh-manga-sources/fixtures/b3-responses.json](../../tools/zh-manga-sources/fixtures/b3-responses.json)<br>[tools/zh-manga-sources/test/batch3.test.mjs](../../tools/zh-manga-sources/test/batch3.test.mjs) | 3 变体精确区分 `service_language`（`zh-CN` vs `en`）与 `translated_language`；`Manga Million` 密钥严禁写入 URL；`PandaChaika` 仅接受 `/archive/...` 相对路径；`batch3.test.mjs` 断言 `61/61` 且 `0` `hostLimited` | `node --test tools/zh-manga-sources/test/batch4-all.test.mjs tools/zh-manga-sources/test/batch3.test.mjs tools/zh-manga-sources/test/zh-sources.test.mjs` |
| **2D** | `antigravity` | `SourceSettingsSheet` 密文保存/清数据文案与 NSFW 关闭瞬时擦除内存密码回归 + 同步更新 Spec v2 架构文档 | [source_settings_sheet.dart](../../client/lib/features/plugins/widgets/source_settings_sheet.dart)<br>`client/test/features/plugins/remaining_6_settings_ui_test.dart`（新增）<br>[extension-spec-v2.md](../architecture/subsystems/extension-spec-v2.md) | 严守 Apple HIG 分组表单规范（`AppleGroupedTextField`，零浮动标签裁切）；测试覆盖 `picacomic`/`jinmantiantang` 密文录入、遮罩、保存、撤权收起及 48dp 三键栏安全区 | `flutter test --no-pub test/features/plugins/remaining_6_settings_ui_test.dart test/features/plugins/source_settings_and_webview_ui_test.dart` + `node scripts/rule-index.mjs check` |

> **Wave 2 合流门禁**：合并 2A–2D 后在根目录实跑完整 `make verify`，并补充 1 份真实 QuickJS + 回环 HTTP 联调验证全部 6 源（`b4-*.js`）在真实 `JsPluginRuntime` 中端到端跑通 `getPopular`/`search`/`getDetail`/`getChapterPages` → `decodeAndTransformPluginImage`。

---

### 3.3 Wave 3：157/157 全量打包验证、独立终审与双仓发布收口

| Track | 推荐 Agent | 核心职责 | 验收门槛 |
| --- | --- | --- | --- |
| **3A** | `codex` | 1. 运行 `node tools/zh-manga-sources/build.mjs --upstream ... --index-pb ... --video-index ... --out <staging>` 产出全量包；<br>2. 核对 `manifest-summary.json` 精确等于 `{"comics":157,"handwritten":82,"videos":33}`，0 非中文源，33 个影视源 SHA-256 逐字节零变化；<br>3. 运行 `CADENCE_ZH_OFFLINE_ONLY=1` 全量 157 源真实 QuickJS 装载与 CSS 选择器检查（0 失败）+ 对 6 个新源执行真实宿主首图解码验证（受网络/账号条件限制的源须记录确切阶段与失败类别，严禁伪造 `verified`）；<br>4. 全量实跑 `make verify`、`flutter build apk --release`、`flutter build windows --release`。 | 全部构建、校验与单测 100% 绿灯；6 源全部可在真实 QuickJS 宿主装载并完成回环/实网验证 |
| **3B** | 独立只读 Review Worker（干净上下文） | 严格对照 [REVIEW.md](../../REVIEW.md) 与 [架构不变量](../architecture/invariants.md) 执行只读终审，核查下节全部 P0/P1 检查项 | 零未解决 P0/P1 |
| **3C** | 发布收口（须经主人授权后推送/发布） | 1. 将通过终审的 157 漫画 + 33 影视产物同步至 `niancapy/cadence-extensions` 独立工作树，跑双重 `--verify-only` 与 `--zh-only` 门禁，确认 `git diff` 中 33 影视脚本 0 变更、非中文脚本 0 新增后提交并按授权推送；<br>2. 主仓按 `.agents/skills/compound-lessons/SKILL.md` 复盘更新 [LESSONS.md](../../LESSONS.md)，清理或归档临时计划文档，按授权合入 `main`。 | 双仓状态干净、版本与验证报告一致 |

---

## 四、独立只读终审（`REVIEW.md`）重点核查清单

独立审阅 Worker 在 Wave 3B 必须逐条实证核查以下 P0/P1 项（每项均需核对实际 diff、调用方与反例测试在 revert 业务改动后真实失败）：

1. **P0 — 安全与 SSRF 边界**：
   - `cadence.http.request({ responseType: "base64" })`、`getBytes`/`postBytes`、`cadence.archive.listZipEntries`、`pluginRangeBytes` 是否对初始 URL 及每一跳重定向均强制执行 `PluginSsrfGuard.verifyPublicUri`（拦截 `127.0.0.1`、`::1`、私网 IP、link-local、编码 authority `%`、非 HTTP(S) 协议、userinfo、DNS rebinding）且跨源剥离 `Authorization`/`Cookie`/`X-Api-Key` 等私有头？
2. **P0 — ZIP/CBZ 防攻击边界**：
   - `plugin_zip_core.dart` 与 `plugin_archive_service.dart` 是否真实拦截：高压缩比 Zip-Bomb（单页流式超 16 MiB 立即中止）、Zip-Slip（`../`、`\`、绝对路径、盘符、重复路径）、Unix 符号链接、加密条目、LFH/CD bit 3 不对称或伪造、损坏 CRC-32、截断 DEFLATE 流、非白名单图片后缀、超 128 MiB 整包降级、超 2048 条目、超 4 MiB CD？
3. **P0 — 凭据、密钥与 18+ 零泄漏**：
   - `picacomic` 密码/Token、`jinmantiantang` 密码/jwttoken、`Manga Million` AES `key`/`iv`、`PandaChaika` 归档 URL 与 `archiveEntry` 是否 100% 禁入房间 `LOAD_MEDIA`、历史、书签、日志及错误堆栈？
   - `SourceSettingsSheet` 与 `SecretBoxBridge` 是否绝不在错误消息中回显明文或密文？
   - 切换 `showNsfw: true -> false`（含并发 `true -> false -> true` 代次跳变）时，`PluginRepositoryService` 是否以单所有权原子清理：`settingsStore` 密文、`cookieJar`、`cadence.storage` 会话令牌、`PluginArchiveCache` 归档分区、`ComicDiskImageCache` 页图分区，并立即取消在途成人下载？
4. **P0 — 兼容性与总量守恒**：
   - `schemaVersion` 保持 `2`，`protocol.v1.json` 零修改，v1/v2/`guoapp` 全部既有单测与 E2E 零破坏；
   - `client/pubspec.yaml` 与 `client/pubspec.lock` 零新增 `pub.dev` 依赖；
   - `cadence-extensions` 产物严格为 **157 中文漫画源 + 33 中文影视源（SHA-256 零变动） + 0 非中文源**，且 6 个新源 ID 与 `index.pb` 完全一致无冲突。
5. **P1 — 协议精确性与测试可证伪性**：
   - `picacomic` HMAC-SHA256 签名（含 query string、`path` 无前导 `/`、全小写输入）与 401 自动刷新 Token 1 次；
   - `jinmantiantang` 响应 Base64 空白清洗 + 32 字节 UTF-8 hex key AES-256-ECB 解密 + `aid` 三档分段公式（`<220980` / `220980..268849` / `268850..421925` / `>=421926`）+ 503/空图节点轮换；
   - `Manga Million` 3 变体 `service_language`（`zh-CN` 用 `zh-CN`，`zh-TW`/`zh-HK` 用 `en`）与 `translated_language` 区分 + 64-bit varint 排序 + 403 重注册；
   - `PandaChaika` 远程 Range 206 与 200 降级缓存双路径均仅按页懒解包（断言 100 页归档首屏只提取可见+前瞻窗口页，不解压未进入窗口页）。

---

## 五、开工前确认的边界项（按 `AGENTS.md` 停下确认规则）

在启动 Wave 1 写代码前，以下 2 项设计决策请协调者/主人确认（如无异议即按默认推荐项推进）：
1. **生产级 `type: "secret"` 密文存储（推荐：Wave 1C 同步落地零依赖 `cadence/secret_box`）**：
   - 当前仓内 `PluginSourceSettingsStore` 生产环境未注入 `encrypt`/`decrypt`，导致真机无法保存 `picacomic`/`jinmantiantang` 密码；
   - **推荐方案**：在 Track 1C 增加 ~160 行跨端零依赖原生 `MethodChannel('cadence/secret_box')`（Android KeyStore / Windows DPAPI / macOS Keychain），直接打通全部账号源真机登录；
   - 若本轮希望严格避免修改原生 Android/Windows/macOS 工程文件，需确认是否改用应用私密目录随机设备密钥 + 现有纯 Dart `aesGcmEncryptRawBytes` 临时方案（安全性低于 OS KeyStore/DPAPI，不推荐）。
2. **`picacomic` 分流策略（推荐：直连 `https://picaapi.picacomic.com` + 透传 `app-channel` 头，不引入裸 IP DNS 劫持）**：
   - 上游 `ChannelDns.kt` 访问明文 `http://68.183.234.72/init` 劫持 DNS 解析到裸 IP，违反 Cadence HTTPS/SSRF 安全基线；默认采用系统 DNS/用户代理直连并保留 `app-channel: 1/2` 设置项。
