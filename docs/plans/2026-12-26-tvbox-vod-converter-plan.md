# Cadence 通用 TVBox 视频源转换器（`tools/vod-converter`）施工计划（2026-12-26）

> 基于主人拍板方向（「不接入直播，只接入视频源，查看这两个项目中怎么解析的，然后把视频源改造成符合当前项目」），对 `youhunwl/TVAPP` 与 `laoma528/awesome-zhuiju-free` 全部视频源协议深度解剖后的架构方案与零文件重叠多轨并行施工交接文档；全部轨道合入并完成全量 `make verify` 与独立 [REVIEW.md](../../REVIEW.md) 审计后归档，不留临时草稿。

- **目标与验收标准**：
  1. **严守拍板边界——100% 专注视频源，零直播 / IPTV 范围**：彻底排除所有 IPTV 直播源（`lives` / M3U / `#genre#` TXT）与非视频播放源（APK、纯网页导航、磁力 BT、网盘搜索、字幕站），完全聚焦将两个仓库中可跨平台落地的 TVBox / 影视仓点播视频源改造成原生 **Cadence Spec v2.2（`mediaType: "video"`）** 插件。
  2. **对齐 `keiyoushi-converter` 成功范式，实现主仓零客户端改动与零文件重叠**：
     - 在主仓 `niancapy/Cadence` 交付纯 Node.js（零第三方 npm 依赖）通用转换器 **`tools/vod-converter/`**（与 [tools/keiyoushi-converter](../../tools/keiyoushi-converter/README.md) 平行，与在途 Item 56 `client/lib/**` **100% 零文件重叠**）；
     - 产出的视频插件严格遵循现有 [Extension Spec v2](../architecture/subsystems/extension-spec-v2.md) 与 [extension-index.v2.schema.json](../../shared/protocol/extension-index.v2.schema.json)，**零 `client/lib/**` 改动、零 `client/pubspec.*` 改动、零 `server/**` / `shared/**` 改动**，原生兼容现有 QuickJS 宿主与 Mihon 风格语言 / `18+` 标记、按需懒安装、SHA-256 验签与情侣房/多人房 `LOAD_MEDIA` 逻辑键同看。
  3. **主仓洁净与独立扩展仓分离交付**：Cadence 主仓严禁硬编码任何具体第三方外站域名、破解密钥或盗版配置 URL（单测全部使用脱敏夹具）；真实转换并经实网直链校验与 NSFW 审核的视频插件，通过 `--merge-into` 合并发布至独立公开仓库 **`niancapy/cadence-extensions`**（与现有 1,243 个漫画源和平共存于同一 `index.v2.json`，并同步输出独立 `video-index.v2.json`），让主人桌面端与 Android 端订阅后立即可用。
  4. **严格 NSFW 三级隔离（解决实测 15/16 MacCMS 混合成人分类风险）**：对纯成人源标 `nsfw: true` + `contentWarning: "nsfw"`；对综合站内混有 `伦理片`/`福利`/`三级`/`里番` 分类的源标 `nsfw: false` + `contentWarning: "mixed"`，并在生成的插件代码内自动植入**默认安全分类与关键词过滤**，彻底杜绝 `showNsfw == false` 时成人内容泄漏。
- **当前状态**：分支 `念念/plan-tvbox-iptv-sources`（基于 `main` @ `afdcccb`）；上游实查基准为 `youhunwl/TVAPP@513fee189b3e24d694bf27d804d7899c58f101ca` 与 `laoma528/awesome-zhuiju-free@b9f7d6393cfa149279d3e51f0789eebbfaf364b1`。本轮仅交付本修订计划、移除旧 IPTV 计划并更新 [开源参考](../architecture/oss-references.md)，零业务代码与依赖锁文件改动。

## 进度

- [x] 按主人拍板彻底移除 IPTV / 直播源规划内容，聚焦视频源解析协议解剖与 Spec v2.2 转换器设计。
- [x] 拉取 `youhunwl/TVAPP@513fee1` 与 `laoma528/awesome-zhuiju-free@b9f7d63` 至临时目录，解析两仓全部 29 个可达单仓（2,486 个 `sites`），并对全部唯一 Type 0（7）、Type 1（77）、Type 4（19）、Type 3 `drpy2`（403）及 `.jar` `ext` 结构执行只读实网探测与模板源码剖析。
- [x] 逐行核对 [extension-index.v2.schema.json](../../shared/protocol/extension-index.v2.schema.json)、[plugin_models.dart](../../client/lib/core/plugin/plugin_models.dart) 与 [js_plugin_runtime.dart](../../client/lib/core/plugin/js_plugin_runtime.dart)，验证转换产物零客户端改动 100% 兼容 Spec v2.2。
- [x] 冻结 `tools/vod-converter/` 模块契约、零文件重叠三轨并行拆分、量化验收门槛与 `niancapy/cadence-extensions` 合并发布流程。
- [ ] **Wave 1 — Track A（并行）**：TVBox 多形态配置加载器 + MacCMS Type 0/1 & Type 4 转换器 + 三级 NSFW 分类器 + Spec v2.2 静态/VM 校验器与脱敏单测。
- [ ] **Wave 1 — Track B（并行）**：`drpy2` 声明式规则/模板编译器（无 `eval` 受限对象提取 + 10 大标准模板 + CSS 选择器编译 + `player_aaaa` 直链提取）与脱敏单测。
- [ ] **Wave 1 — Track C（待 A/B 契约对齐后收口）**：`cli.mjs`（转换/去重/实网探活/`--verify-only`/`--merge-into`）+ `cadence-plugin-check.mjs` + `client/test/e2e_vod_converter_quickjs_test.dart` 真实 QuickJS 联调 + `Makefile` & 文档更新。
- [ ] **Wave 2 — 审阅与扩展仓发布**：全量 `make verify` + 独立 [REVIEW.md](../../REVIEW.md) 审计 + 实跑两仓转换并经实网/NSFW 审核后合并发布至 `niancapy/cadence-extensions`。

---

## 一、两仓视频源全量真实解析机制深度解剖（100% 实证）

### 1.1 上游仓库精确基线与视频源总体盘点

- **`youhunwl/TVAPP`** @ `513fee189b3e24d694bf27d804d7899c58f101ca`（2026-12-24，37.4 GiB，279 文件）：主体为 Android TV APK 安装包仓（228 `.apk`）；视频源仅位于 `README.md`「接口源」区块的 **32 条 TVBox 配置外链**（单仓 26 + 多仓 6）。
- **`laoma528/awesome-zhuiju-free`** @ `b9f7d6393cfa149279d3e51f0789eebbfaf364b1`（2026-12-26，2.08 MiB，53 文件，CC BY 4.0）：`resources/resources.json` 共 137 条，视频配置仅位于 `tvbox_config` 的 **17 条**（含 1 条工具网页，有效配置外链 16 条，博客另提 1 条但 403）；其余 55 条 `online_video` 均为异构网页首页、17 条磁力 BT、20 条开源项目、15 条播放器/App、8 条字幕/网盘搜索，均无统一结构化视频 API。
- **两仓去重后共 46 条唯一 TVBox 配置外链**（跨仓重叠 4 条）：实测 37 条可达，经宽松 JSON 清洗（剥离 `//`、`/* */`、行首 `#` 注释、尾逗号与尾随 HTML）及图片伪装头（JPEG/PNG + `**` Base64）解包后，**成功解析 29 个单仓共 2,486 个 `sites` 站点**，另含 6 个多线路（`urls`，共 157 条子线路）与 1 个多仓（`storeHouse`，共 6 个子仓）。

| 视频源类型 | 原始站点数 | 去重唯一源 | 实网探活结果 | 转换策略与预估可转化数 |
| --- | ---: | ---: | --- | --- |
| **Type 0：MacCMS XML**（`provide/vod/at/xml`） | 8 | 7 | **4/7 可达（57.1%）**，4/4 全部直链 `.m3u8`/`.mp4` | **Tier 1 直接转换**（纯 JS 安全 XML/CDATA 解析）：**~4 个** |
| **Type 1：MacCMS JSON**（`provide/vod`） | 97 | 77 | **43/77 可达（55.8%）**，其中 **34/43（79.1%）直链 `.m3u8`/`.mp4`**，9/43 需外部解析页 | **Tier 1 直接转换**（剔除 9 个非直链站）：**~34 个**（展开多仓后 ~45–60 个） |
| **Type 4：远程 VOD JSON API** | 20 | 19 | **8/19 可达（42.1%）**，其中 **3 个返回有效 VOD 目录**，5 个为网盘推送空壳 | **Tier 1 直接转换**（过滤空壳推送站）：**~3 个** |
| **Type 3：`drpy2` JS 规则** | 411 | 403 | **353/403 规则文件可达（87.6%）**；325 为 `var rule`（204 纯声明式 + 121 自定义 JS 钩子）；抽检 30 个声明式站点 **12/30（40%）`host` 可达** | **Tier 2 声明式/模板编译**（覆盖 147 条无自定义 `lazy: js:` 候选规则，剔除需嗅探与死链）：**~30–50 个** |
| **Type 3：Android `.jar`（`csp_*`）** | 1,778 | — | 其中 1,588 为 Dalvik 私有爬虫/云盘/推送黑盒；另含 `csp_AppYsV2`（46，公开 REST URL）与 `csp_MacCMS`（9，公开 MacCMS URL） | 1,723 个 `.jar` **诚实跳过**；仅对白名单 `csp_AppYsV2` / `csp_MacCMS` 作为可选公开 REST 提取（绝不逆向 JAR） |
| **Type 3：Python（`.py`）** | 172 | — | 依赖 Android 内嵌 CPython 解释器 | **诚实跳过**（违背零依赖与跨平台红线） |
| **合计（单仓直出预估）** | **2,486** | — | — | **预计首期稳定转化 70–100 个实网可达、零嗅探、原生 Spec v2.2 视频插件** |

---

### 1.2 四类视频源真实解析协议逐类解剖

#### 1. Type 0 — MacCMS XML（`provide/vod/at/xml`，8 站 → 7 唯一 → 4 活站）
- **请求协议**：
  - 分类列表：`GET <api>?ac=list` → 返回 `<rss><class><ty id="1">电影</ty>...</class><list page="1" pagecount="..." pagesize="20" recordcount="...">...</list></rss>`；
  - 热门/最新：`GET <api>?ac=videolist&pg=<page>`（可选 `&t=<typeId>` 过滤分类）；
  - 关键词搜索：`GET <api>?ac=videolist&wd=<keyword>&pg=<page>`；
  - 剧集详情：`GET <api>?ac=videolist&ids=<vodId>`。
- **响应结构实测**：全部 4 个活站均返回标准 `<video>` 节点（`<id>`、`<tid>`、`<name><![CDATA[...]]></name>`、`<type>`、`<pic>`、`<lang>`、`<area>`、`<year>`、`<note><![CDATA[...]]></note>`、`<actor>`、`<director>`、`<des><![CDATA[...]]></des>`、`<dl><dd flag="..."><![CDATA[第01集$https://.../index.m3u8#第02集$...]]></dd></dl>`）。
- **QuickJS 零改动运行验证**：使用 ~70 行纯 JS 线性扫描 XML 标签 + `<![CDATA[...]]>` 解包 + HTML 实体解码器（零正则回溯、零 XXE、零外部库），通过 `cadence.http.request` 即可在现有 QuickJS 宿主 100% 原生运行。
- **关键实测风险**：**4/4 活站全部为综合站混杂成人分类**（例如 `19:福利`、`34:伦理片`、`55:伦理`、`56:港台三级`、`57–59:韩/西/日伦理`），必须在生成插件内实施默认分类过滤！

#### 2. Type 1 — MacCMS JSON（`provide/vod`，97 站 → 77 唯一 → 43 活站 → 34 直链站）
- **请求协议**：
  - 分类：`GET <api>?ac=list` → `{ class: [{ type_id, type_name }], list, pagecount }`；
  - 热门/最新：`GET <api>?ac=detail&pg=<page>`；
  - 搜索：`GET <api>?ac=detail&wd=<keyword>&pg=<page>`；
  - 详情：`GET <api>?ac=detail&ids=<vodId>`。
- **响应字段实测**：`list[]` 标准字段为 `vod_id`、`type_id`、`type_name`、`vod_name`、`vod_pic`、`vod_remarks`、`vod_year`、`vod_area`、`vod_class`、`vod_actor`、`vod_director`、`vod_content`、`vod_play_from`（以 `$$$` 分隔多条线路名）、`vod_play_url`（先以 `$$$` 分线路，再以 `(?<!&)#` 分集，集内以 `$` 分「集名$播放地址」）。
- **直链判定与 `playUrl` 过滤**：实测 34/43 活站返回直接可播的 `.m3u8` / `.mp4` 流（多站直链率达 100%，如 983/983 集）；另 9/43 活站仅返回官方视频页链接或依赖 `site.playUrl` 第三方解析接口——转换器在 `--probe-live` 阶段自动检测并剔除非直链线路/站点，生成插件仅保留匹配 `^https?://.+\.(m3u8|mp4)(\?|$)` 的安全直链，不调用任何外站 VIP 嗅探接口。
- **关键实测风险**：抽检 16 个活站中 **15/16（93.8%）含混杂成人分类**（`伦理片`、`港台三级`、`里番动漫` 等），必须归类为 `contentWarning: "mixed"` 并在运行时默认过滤成人分类与条目！

#### 3. Type 4 — Remote VOD JSON API（20 站 → 19 唯一 → 8 活站 → 3 有效影视站）
- **请求协议**：TVBox 远程统一代理 JSON 接口：
  - 首页/分类：`GET <api>?pg=<page>` 或 `?t=<tid>&pg=<page>` → `{ class: [...], list: [{ vod_id, vod_name, vod_pic, vod_remarks }] }`；
  - 搜索：`GET <api>?wd=<keyword>&pg=<page>`；
  - 详情：`GET <api>?ids=<vodId>` → `{ list: [{ vod_id, vod_name, vod_pic, vod_content, vod_play_from, vod_play_url }] }`；
  - 选集取流：若 `vod_play_url` 中已为直链 `.m3u8`/`.mp4` 直接播放；否则请求 `GET <api>?play=<rawUrl>&flag=<lineName>`，解析返回的 `{ url, header? }`，仅放行直链且拒收 `parse: 1` 需 WebView 嗅探的响应。
- **实测剔除**：8 个活站中 5 个实为网盘推送/搜索代理（`?pg=1` 返回空 `list`），转换器将其归入 `empty_or_push_only_type4` 诚实跳过，仅保留真实返回有效点播目录与直链的站点。

#### 4. Type 3 — `drpy2` JS 规则与模板体系（411 站 → 403 唯一 → 353 文件可达 → 325 `drpy2`）
经实际拉取全部 403 条规则文件与上游 `模板.js`（`muban.js`，14,303 字节）源码级解剖：

| `drpy2` 规则子分类 | 数量 | 占 325 条 `drpy2` 比例 | 技术剖析与 Cadence 处理策略 |
| --- | ---: | ---: | --- |
| **标准模板声明式**（`模板: 'mxpro' \| '首图2' \| 'mxone5' \| '短视2' \| '海螺3' \| '首图' \| 'vfed' \| '短视'`） | **86** | 26.5% | **Tier 2 优先编译**：`muban.js` 中 8 大模板占全部模板引用的 100%，全由标准 CSS 选择器（`&&` 链式取节点/属性、`;` 字段分隔、`:eq/:gt/:lt` 索引切片、`#id` 线路索引）定义，直接编译为 `cadence.html.parse` + `doc.select`/`doc.extract`，**全程零 `eval`**！ |
| **自定义选择器声明式**（无模板，纯字符串/CSS 规则 `推荐`/`一级`/`二级`/`搜索`） | **118** | 36.3% | **Tier 2 通用编译**：静态编译与模板相同的声明式选择器语法；在 204 条纯声明式规则中：<br>• **`play_parse: false` 且无 `lazy: js:`（60 条）**：直接从详情页/播放页提取直链；<br>• **`play_parse: true` 且无 `lazy: js:`（87 条）**：通过纯数据解析 MacCMS 播放页内嵌 `<script>var player_aaaa = {...}</script>`（支持 `encrypt: 0` 明文、`encrypt: 1` `unescape`/`decodeURIComponent`、`encrypt: 2` `cadence.crypto.base64Decode` + `unescape`）提取直链 `.m3u8`/`.mp4`；非直链/需外部解析器或嗅探则排除！<br>• **含 `lazy: js:`（57 条）或嗅探/WebView 关键词（38 条）**：诚实归入 `custom_drpy_lazy_or_sniff` 跳过！ |
| **自定义 `js:` 钩子**（`一级`/`二级`/`搜索` 含内联任意 JS） | **121** | 37.2% | **诚实排除**（归入 `custom_drpy_js_hook`）：依赖 `drpy2` 私有全局同步函数（`request`/`pdfh`/`pdfa`/`pd`/`jsp`/`cheerio`）与动态拼接，不可安全无 `eval` 转换。 |
| **CatVod ESM JS（13）+ 其他脚本（15）+ 失效规则文件（50）** | 78（占 403） | — | 分别归入 `catvod_esm_unsupported`、`non_drpy_script`、`rule_fetch_failed` 诚实记录。 |

#### 5. Type 3 — Android `.jar`（1,778 站）与 `.py`（172 站）的诚实边界
- **为什么不直接运行 `.jar` 与 `.py`**：`.jar` 依赖 Android Dalvik/ART `DexClassLoader` 动态执行未签名第三方字节码（Windows/macOS/iOS 物理不可运行，Android 上亦严重违背安全红线）；`.py` 依赖内嵌 CPython 解释器（违背零依赖红线）。
- **有限且安全的白名单提取**：经实查全部 1,778 个 `.jar` 站点的 `api` 分布，绝大多数（1,588 站）为私有爬虫/云盘/B 站/推送黑盒，直接诚实跳过；仅以下两类 `ext` 明确携带公开 HTTP 接口地址、无需任何逆向或私有密钥：
  - `csp_AppYsV2`（46 站）：`ext` 为公开 `http(s)://.../xgapp.php/v2/` 或 `/api.php/app/` REST JSON 接口（支持标准 `?pg=&tid=`、`video_detail?id=`、`search?text=`，可选作为 Tier 1b 白名单适配器提取）；
  - `csp_MacCMS`（9 站）：`ext` 为 `{"site":["https://..."]}` 指向标准 MacCMS 站点（自动探测 `/api.php/provide/vod/`，可用则复用 Type 1 编译器）。

---

## 二、Cadence Spec v2.2 视频插件契约核查（零客户端改动证明）

逐项对照 [extension-index.v2.schema.json](../../shared/protocol/extension-index.v2.schema.json)、[plugin_models.dart](../../client/lib/core/plugin/plugin_models.dart) 与 [js_plugin_runtime.dart](../../client/lib/core/plugin/js_plugin_runtime.dart) 现网实现，确认转换产物 **100% 原生兼容，零 `client/lib/**` / `shared/**` / `server/**` / `pubspec.*` 改动**：

| 契约项 | 现网客户端与 Schema 校验规则 | `tools/vod-converter` 产出规范 | 兼容性结论 |
| --- | --- | --- | --- |
| `schemaVersion` & `mediaType` | `schemaVersion: 2`，`mediaType: "video"`（`type` 省略或同为 `"video"`） | 固定输出 `schemaVersion: 2, mediaType: "video"` | **100% 兼容** |
| `id` | `^[a-zA-Z0-9][a-zA-Z0-9._-]{1,63}$` 且通过 `ComicKey` 校验（禁 `www.`/协议前缀/媒体后缀） | 规范化为 `vod.<lang>.<slug>`（冲突时追加 6 位短哈希），严格过 `ComicKey` 正则 | **100% 兼容** |
| `name` & `description` | 严格通过 `PlainText`（禁 `//`、`www.`、`token=`、控制字符、媒体后缀），`description <= 240` 字符 | 自动清洗 emoji/URL/非法字符并截断，确保 100% 过 `PlainText` | **100% 兼容** |
| `lang` & `nsfw` & `contentWarning` | BCP-47（如 `"zh"`）；`nsfw: bool`；`contentWarning: "safe" \| "mixed" \| "nsfw"`（`nsfw === (contentWarning === 'nsfw')`） | 自动映射为 `lang: "zh"`（或站点语言）与三级安全标，**与 Item 56 Mihon 语言筛选 & `18+` 标记无缝联动** | **100% 兼容** |
| `baseUrl` & `scriptUrl` & `sha256` | `baseUrl` 允许 `http://` 或 `https://`（无片段无凭证）；`scriptUrl` 为相对路径 `./plugins/<id>.js`（由 HTTPS 索引同源解析）；`sha256` 64 位小写 Hex | 严格满足；**刻意省略可选 `origin` 字段**（因现网 Schema 锁定 `origin.provider === "keiyoushi"`，溯源完整记录于 `conversion-report.json` 与顶层 `repo.upstreamCommit`，避免触碰 `shared/**` 与 `client/lib/**`！） | **100% 兼容（零改 Schema）** |
| `capabilities` & 异步导出 | `["popular", "latest", "search", "detail", "streams"]`，对应 `globalThis.getPopular` / `getLatest` / `search` / `getDetail` / `getStream` 全部为 `AsyncFunction` | 全部生成 `async function`，通过 `vm.Script` 与真实 QuickJS 双重校验 | **100% 兼容** |
| `mediaId` & `epId` 逻辑键 | Spec v2 下 `JsPluginRuntime` 对视频 `mediaId` 与 `epId` 均调用 `comic.comicId()` 严格校验（禁 URL、斜杠、`.` 后缀） | 统一采用 **`v1:<base64url>`** 确定性逻辑键编码（字符集 `[A-Za-z0-9_-]`，零 `.` 与 `/`），跨端一致，无缝进入情侣房/多人房 `LOAD_MEDIA` 且绝不泄漏真实视频 URL | **100% 兼容** |
| `getDetail` & `getStream` 返回值 | `MediaDetail.fromJson` 读 `{ title, cover, desc, lines: [{ name, episodes: [{ epId, title }] }] }`；`PlayStreamSource.fromJson` 读 `{ url, format, httpHeaders }`；列表项支持 `coverHeaders` | 将 `year`/`area`/`type`/`actor` 优雅格式化写入 `desc` 与 `remark`；`getStream` 返回经直链校验的 `url`、`format: "hls" \| "mp4"` 与同源/声明 `httpHeaders` | **100% 兼容** |
| QuickJS 宿主运行库 | 已内置 `cadence.http`（支持 `http://` 与 `https://`、跨源重定向去私密头、8 MiB 响应上限）、`cadence.html.parse`（支持 CSS3 + `:contains` + `extract` + 最近 8 文档窗口）、`cadence.crypto`（含 `base64Decode` / `base64UrlEncode` / `md5` / `sha256` / `aesDecrypt`） | 转换生成代码 100% 仅调用 `cadence.http`、`cadence.html`、`cadence.crypto`，**禁用 `eval`/`Function`/`fetch`/`setTimeout`/`console`** | **100% 兼容** |

---

## 三、`tools/vod-converter/` 架构设计与核心模块契约

### 3.1 总体转换流水线

```mermaid
flowchart LR
    In["输入源（离线 JSON / 上游配置 URL /\n多仓 storeHouse / 多线路 urls / drpy2 规则）"] --> Loader["lib/config-loader.mjs\n宽松 JSON 清洗 + 图片头 ** Base64 解包\n多仓展开 + 白名单站点提取 + 跳过统计"]
    Loader --> Dedupe["去重归一\n按规范化 API / host 去重\n剔除 .jar / .py / 直播 lives"]
    Dedupe --> T1["Tier 1 编译器\nengines/maccms.mjs (Type 0 XML / Type 1 JSON)\nengines/type4.mjs (Type 4 API)\n可选白名单 AppYsV2"]
    Dedupe --> T2["Tier 2 编译器\nengines/drpy2/*\n10 大 muban 模板 + CSS 选择器\n+ player_aaaa(encrypt 0/1/2) 直链提取"]
    T1 --> NSFW["lib/nsfw-classifier.mjs\n三级分级: safe / mixed(内嵌过滤) / nsfw"]
    T2 --> NSFW
    NSFW --> Render["engines/runtime.mjs\n生成 Spec v2.2 视频插件 JS\n(v1: 逻辑键 + cadence.* 异步导出)"]
    Render --> Verify["lib/verifier.mjs\n禁用 API 扫描 + vm.Script 装载\n+ Schema 校验 + SHA-256 + 可选实网探活"]
    Verify --> Out["产物输出（默认 dist/cadence-vod-repo/）\nindex.v2.json + plugins/vod.*.js\nconversion-report.json / .md"]
    Out -->|"--merge-into"| ExtRepo["独立公开扩展仓\nniancapy/cadence-extensions\n(合并 index.v2.json + 独立 video-index.v2.json)"]
```

### 3.2 冻结的跨轨模块接口契约（Node.js 24/26 原生 ESM，零外部 npm 依赖）

```js
// === Track A: tools/vod-converter/lib/config-loader.mjs ===
// 解析单仓 JSON / 宽松注释与尾注 HTML JSON / 图片伪装头 ** Base64、多线路 urls、多仓 storeHouse
// 自动忽略 lives 直播源字段，精确统计跳过项（jar_spider / py_spider / invalid_url / encrypted_unsupported）
export function parseTvboxBytes(buffer, { baseUrl = '', sourceLabel = '' } = {});
// 返回 { kind: 'single' | 'multi_route' | 'multi_repo', routes: [], sites: NormalizedSite[], skipped: SkipEntry[] }

// === Track A: tools/vod-converter/lib/key-codec.mjs ===
export const KEY_PREFIX = 'v1:';
export function encodeKey(raw);   // 'v1:' + base64url(utf8)
export function decodeKey(key);   // 严格校验前缀与合法 UTF-8，拒控制字符
export function makePluginId({ lang = 'zh', name, apiUrl, usedIds }); // 'vod.zh.<slug>' 保证合法且唯一

// === Track A: tools/vod-converter/lib/nsfw-classifier.mjs ===
// 返回 { nsfw: boolean, contentWarning: 'safe' | 'mixed' | 'nsfw', blockedCategoryIds: string[], blockedCategoryPattern: string }
export function classifySiteNsfw({ name, url, categories = [], sampleTitles = [] });

// === Track A: tools/vod-converter/lib/verifier.mjs ===
// 复用 shared/protocol/protocol.v1.json 与 extension-index.v2.schema.json 规则
export function validateVideoManifest(manifest);
export function verifyVideoPlugin(sourceBytesOrString); // 返回 { ...manifest, sha256 }
export function verifyIndexBundle(outDir);              // 对应 --verify-only 全量复核

// === Track A: tools/vod-converter/engines/maccms.mjs & type4.mjs ===
export function compileMacCmsSite(site, options); // 支持 type 0 XML & type 1 JSON（含 mixed 成人分类过滤）
export function compileType4Site(site, options);  // 支持 type 4 远程 VOD API（拒 parse:1 嗅探）

// === Track B: tools/vod-converter/engines/drpy2/index.mjs ===
// 严格禁止 eval / Function / 任意自定义 js: 钩子
export function parseDrpy2Rule(rawJsText);
// 返回 { status: 'ok', rule } | { status: 'blocked', reason: 'custom_drpy_js_hook' | 'custom_drpy_lazy_or_sniff' | 'catvod_esm_unsupported' | 'non_drpy_script' | 'missing_host_or_selectors' }
export function compileDrpy2Site(site, rawJsText, options);
// 返回 { status: 'passed', manifest, code, tier: 'drpy2-muban' | 'drpy2-selector' } | { status: 'blocked', reason }
```

### 3.3 `mixed` 综合站成人分类默认过滤机制（防 P0 NSFW 泄漏）

针对实测 **4/4 Type 0 站** 与 **15/16 Type 1 站** 在主流片库中夹带 `伦理片`/`福利`/`港台三级`/`里番动漫` 的真实情况：
1. **转换期分级**：
   - 若站点名/URL 命中成人特征，或有效分类中成人分类占比 `>= 50%` → 标记 `nsfw: true, contentWarning: "nsfw"`（`showNsfw == false` 时整个扩展在 Cadence 商店、图源与全局搜索中彻底隐藏）；
   - 若主流综合站含少量成人子分类（占比 `< 50%`）→ 标记 `nsfw: false, contentWarning: "mixed"`，并将探测到的成人 `type_id` 列表注入生成插件的 `BLOCKED_TYPE_IDS` 常量；
   - 若零成人分类 → 标记 `nsfw: false, contentWarning: "safe"`。
2. **运行期硬过滤（内嵌于所有 `nsfw: false` 生成插件）**：
   - `getPopular` / `getLatest` / `search` 返回的每条影片均检查：`type_id` 不在 `BLOCKED_TYPE_IDS` 且 `type_name` / `vod_class` / `vod_name` 不命中保守成人分类正则（`/(?:伦理|福利|三级|成人|里番|情色|无码|有码|麻豆|18\+|AV女优)/i`）；
   - `getDetail` 若命中被过滤分类则直接抛出标准不可用错误，绝不绕过详情页进入播放。

### 3.4 独立公开扩展仓（`niancapy/cadence-extensions`）合并交付路线

遵循 `keiyoushi-converter` 既定隔离规范：**真实第三方站点脚本绝不提交进 `niancapy/Cadence` 主仓**，默认输出至被 `.gitignore` 忽略的 `dist/cadence-vod-repo/`，在 Wave 2 通过独立公开仓库 `niancapy/cadence-extensions` 发布：
1. **双视图无损共存**：
   - 使用 `node tools/vod-converter/cli.mjs --merge-into <cadence-extensions>/index.v2.json` 将通过 `--probe-live` + `--verify-only` + NSFW 复核的视频插件（`plugins/vod.*.js`）无损合并进 `niancapy/cadence-extensions` 的统一 `index.v2.json`（保留全部 1,243 个 `kei.*` 漫画扩展零改动，按 `id` 严格防冲突）；
   - 同时在扩展仓生成纯视频子索引 `video-index.v2.json`（仅含 `mediaType: "video"` 条目），满足用户「全媒体一仓通订」或「仅订视频源」两种偏好。
2. **上线前实网质量门禁（执行于 Wave 2 发布前）**：
   - 启用 `--probe-live` 逐源实测：`getPopular(1)` 返回 `>= 1` 条合法视频、`getDetail` 返回 `>= 1` 条线路与剧集、`getStream` 返回合法 `.m3u8`/`.mp4` 公网直链且 HTTP 状态为 2xx/3xx，自动淘汰死链、Cloudflare 挑战、空壳推送与需嗅探站点；
   - 输出并留档 `conversion-report.md`（统计总扫描数、通过数、按类型分布、NSFW 分级数、跳过原因全表），供主人透明检视。

---

## 四、零文件重叠三轨并行施工切分（支持 `antigravity` + `codex` 并发）

### 4.1 并行拓扑与专属文件归属矩阵（与 Item 56 `client/lib/**` 亦 100% 零重叠！）

```mermaid
flowchart LR
    W1A["Wave 1 · Track A (并行)\nconfig-loader + key-codec +\nnsfw-classifier + verifier +\nmaccms(0/1) + type4 + runtime"] --> W1C["Wave 1 尾部 · Track C\ncli.mjs(--verify-only/--merge-into) +\ncadence-plugin-check +\nQuickJS E2E 测试 + Makefile + Docs"]
    W1B["Wave 1 · Track B (并行)\ndrpy2 muban 模板目录 +\n无 eval 规则解析 + 选择器编译 +\nplayer_aaaa 直链提取 + 单测"] --> W1C
    W1C --> W2["Wave 2 收口与发布\n全量 make verify + REVIEW.md 独立审计 +\n实跑两仓转换并发布至 niancapy/cadence-extensions"]
```

| 波次与轨道 | 专属文件清单（严格满足 `A ∩ B = A ∩ C = B ∩ C = ∅` 且与 `client/lib/**` 交集为 `∅`） | 核心交付内容与验收焦点 |
| --- | --- | --- |
| **Wave 1 · Track A**<br>配置加载、校验器、NSFW 分级与 MacCMS/Type 4 编译器 | **全部新增**：<br>- `tools/vod-converter/lib/config-loader.mjs`<br>- `tools/vod-converter/lib/key-codec.mjs`<br>- `tools/vod-converter/lib/nsfw-classifier.mjs`<br>- `tools/vod-converter/lib/verifier.mjs`<br>- `tools/vod-converter/engines/runtime.mjs`<br>- `tools/vod-converter/engines/maccms.mjs`<br>- `tools/vod-converter/engines/type4.mjs`<br>- `tools/vod-converter/test/fixtures/maccms-fixtures.mjs`<br>- `tools/vod-converter/test/maccms-type4.test.mjs` | 1. 宽松 TVBox JSON 清洗（`//`/`/* */`/行首 `#`/尾逗号/尾随 HTML）、图片伪装头 `**` Base64 解包、`urls`/`storeHouse` 解析、忽略 `lives`、精确记录 `.jar`/`.py` 跳过统计，并支持白名单 `csp_AppYsV2`/`csp_MacCMS` 提取；<br>2. Type 0 纯 JS XML/CDATA 与 Type 1 JSON、Type 4 远程 API 编译，内置 `.m3u8`/`.mp4` 直链过滤与 `v1:` 逻辑键；<br>3. 三级 NSFW 分类器（`safe`/`mixed`/`nsfw`）与 `mixed` 运行期成人分类过滤；<br>4. `verifier.mjs`（禁用 `eval`/`Function`/`fetch`/`setTimeout`、`vm.Script` 装载、Schema + `PlainText` + `ComicKey` + 异步导出 + SHA-256 核验）。 |
| **Wave 1 · Track B**<br>（与 Track A 100% 并行）<br>`drpy2` 声明式规则与模板编译器 | **全部新增**：<br>- `tools/vod-converter/engines/drpy2/muban-catalog.mjs`<br>- `tools/vod-converter/engines/drpy2/rule-parser.mjs`<br>- `tools/vod-converter/engines/drpy2/selector-compiler.mjs`<br>- `tools/vod-converter/engines/drpy2/player-aaaa.mjs`<br>- `tools/vod-converter/engines/drpy2/index.mjs`<br>- `tools/vod-converter/test/fixtures/drpy2-fixtures.mjs`<br>- `tools/vod-converter/test/drpy2.test.mjs` | 1. 内嵌 10 大标准模板定义（`mxpro`、`mxone5`、`首图`、`首图2`、`短视`、`短视2`、`海螺2`、`海螺3`、`vfed`、`默认`）；<br>2. **全程零 `eval`** 的受限 JS 对象提取器，安全识别并拦截自定义 `一级`/`二级`/`搜索`/`lazy` `js:` 钩子与嗅探/WebView 规则；<br>3. 将 `drpy2` 选择器（`&&` / `;` / `:eq` / `:gt` / `:lt` / `#id`）静态编译为标准 `cadence.html.parse` 调用（严守 8 文档上限）；<br>4. 纯数据解析 MacCMS 播放页 `player_aaaa` JSON（`encrypt: 0/1/2`）并严格校验直链 `.m3u8`/`.mp4`。 |
| **Wave 1 尾部 · Track C**<br>CLI、去重合并、真实 QuickJS 联调与 CI 接线 | **新增**：<br>- `tools/vod-converter/package.json`<br>- `tools/vod-converter/README.md`<br>- `tools/vod-converter/cli.mjs`<br>- `tools/vod-converter/cadence-plugin-check.mjs`<br>- `tools/vod-converter/test/cli-and-e2e.test.mjs`<br>- `client/test/e2e_vod_converter_quickjs_test.dart`<br>**修改**：<br>- `Makefile`（仅在 `test-plugins` 新增 1 行 `node --test tools/vod-converter/test/*.test.mjs`）<br>- `docs/architecture/subsystems/extension-spec-v2.md`（补充 `tools/vod-converter/` 说明） | 1. 完整 CLI：支持离线输入与上游配置列表、按规范化 URL 去重、可选 `--probe-live` 实网直链/分类检测、`--verify-only` 强检、`--merge-into` 与漫画索引安全合并、生成 `conversion-report.json/.md`；<br>2. **真实 Flutter QuickJS 端到端联调测试**（`client/test/e2e_vod_converter_quickjs_test.dart`）：订阅生成产物 → 懒安装 → `getPopular`/`getLatest`/`search`/`getDetail`/`getStream` → 验证 Type 0 XML / Type 1 JSON / Type 4 / `drpy2` 模板全部跑通、验证 `mixed` 站成人分类已被过滤、验证 `nsfw: true` 站在 `showNsfw == false` 时完全不可见、验证 `v1:` 逻辑键零 URL 泄漏；<br>3. 接入 `Makefile` `test-plugins` 并更新文档。 |

### 4.2 各轨必跑定向验证命令

- **Track A**：
  ```powershell
  node --test tools/vod-converter/test/maccms-type4.test.mjs
  ```
- **Track B**：
  ```powershell
  node --test tools/vod-converter/test/drpy2.test.mjs
  ```
- **Track C & Wave 2 全量收口**：
  ```powershell
  node --test tools/vod-converter/test/*.test.mjs
  cd client; flutter analyze --no-pub; flutter test --no-pub test/e2e_vod_converter_quickjs_test.dart
  cd ..; make verify
  node scripts/rule-index.mjs check
  ```

---

## 五、量化验收门槛与独立 `REVIEW.md` 对抗性审阅清单

### 5.1 量化验收门槛（全部由确定性自动化测试断言）

| 验收维度 | 硬性通过标准 |
| --- | --- |
| **零客户端/依赖/服务端破坏** | `git diff afdcccb..HEAD -- client/lib/ client/pubspec.yaml client/pubspec.lock server/ shared/` **完全为空**；全仓零硬编码具体第三方盗版站域名、密钥或真实站点脚本。 |
| **配置提取与跳过透明性** | 脱敏单测 100% 覆盖标准 JSON、宽松注释 + 尾逗号 + 尾随 HTML JSON、JPEG/PNG + `**` Base64、`urls` 多线路、`storeHouse` 多仓；自动忽略 `lives` 直播字段；`.jar` 与 `.py` 准确计数归入跳过统计。 |
| **四类视频源脱敏全链路通过** | 脱敏夹具在 Node 模拟宿主与**真实 Flutter QuickJS**（`e2e_vod_converter_quickjs_test.dart`）双端 100% 跑通 Type 0 MacCMS XML（含 CDATA 与实体）、Type 1 MacCMS JSON（含 `$$$` 多线路与过滤非直链）、Type 4 远程 API（含 `?play=&flag=` 与拒 `parse: 1`）、`drpy2` 模板（`mxpro`/`首图2`/`mxone5` 等 + `player_aaaa` `encrypt: 0/1/2`）。 |
| **安全与禁用 API 门禁** | `verifier.mjs` 100% 拒绝含 `eval`/`Function`/`require`/`fetch`/`setTimeout`/`console`、非 `AsyncFunction` 导出、非法 `PlainText`、非法 `id`、`mediaType !== 'video'`、非法 `origin` 或 SHA-256 篡改的脚本；`--verify-only` 在破坏索引 `repo` 元数据或篡改任意插件 1 字节时必须非零退出。 |
| **NSFW 三级隔离与零泄漏** | 纯成人站标 `nsfw: true` 且在 `showNsfw == false` 时不可见；`mixed` 综合站返回含 `伦理片`/`福利`/`港台三级` 影片时，生成插件在 `getPopular`/`getLatest`/`search`/`getDetail` 100% 过滤掉成人条目且正常返回安全电影/剧集。 |
| **逻辑键与红线 3 守恒** | 全部转换产出的 `mediaId` 与 `epId` 均以 `v1:` 开头并通过 [protocol.v1.json](../../shared/protocol/protocol.v1.json) `ComicKey` 校验，绝不包含 `http(s)://`、`.m3u8`、`.mp4` 或签名参数。 |
| **索引合并零破坏** | `--merge-into` 合并进含既有 `kei.*` 漫画扩展的 `index.v2.json` 后，整份索引 100% 通过 `extension-index.v2.schema.json` 校验，既有漫画条目数量、字段与 SHA-256 字节零改动，重复 `id` 直接报错中止。 |

### 5.2 独立 `REVIEW.md` 对抗性审阅清单（Wave 2 干净上下文必查）

- [ ] **P0 — `drpy2` 规则解析零 `eval` 审计**：核查 `rule-parser.mjs` 是否严禁使用 `eval`、`new Function` 或在未隔离上下文执行外部规则代码；传入恶意 `var rule = { host: (() => process.exit(1))() }` 或 `一级: "js:..."` 时必须静态拒绝归入阻塞清单。
- [ ] **P0 — `mixed` 站成人过滤绕过审计**：核查生成插件是否同时校验 `type_id` 黑名单与 `type_name`/`vod_class`/`vod_name` 关键词；核查当恶意接口在 `getDetail` 返回成人影片或换用未在 `?ac=list` 出现的新成人分类名时，是否仍会被安全拦截。
- [ ] **P0 — 播放页 `player_aaaa` 提取与防 SSRF/注入**：核查 `player-aaaa.mjs` 是否仅做受限括号匹配 + `JSON.parse`（严禁执行 `<script>` 内任意 JS），且解码后仅放行经 `^https?://` 校验的直链 `.m3u8`/`.mp4`，拒绝 `javascript:`、`file:`、私网地址与畸形编码。
- [ ] **P0 — QuickJS 8 文档上限与分页陷阱（[LESSONS.md](../../LESSONS.md) 既有教训）**：核查 `drpy2` 生成脚本解析 HTML 时绝不并发持有超过 8 份文档句柄，且先读完首屏元数据再决定是否翻页。
- [ ] **P1 — Schema 与客户端双端对拍**：核查转换器输出的 `index.v2.json` 与 `plugins/*.js` 同时通过 `shared/protocol/extension-index.v2.schema.json`、`verifier.mjs --verify-only` 与 `client/test/e2e_vod_converter_quickjs_test.dart` 真实 Flutter 商店订阅加载。
- [ ] **P1 — 测试有效性（[test-standards.md](../rules/test-standards.md)）**：抽查撤回 `mixed` 成人过滤、撤回非直链过滤、撤回 `eval` 拦截或撤回 `v1:` 逻辑键编码后，对应测试确能红灯失败。

---

## 六、已排除的死路 / 关键架构权衡

1. **彻底不接入任何 IPTV / 直播源**：严格遵照主人拍板，聚焦点播视频源转换；所有 TVBox 配置内的 `lives` 字段在 `config-loader.mjs` 中直接跳过，不改 `WatchPage` 或客户端播放器。
2. **绝不修改 `client/lib/**` 或 `shared/protocol/extension-index.v2.schema.json`**：通过让转换产物省略可选 `origin` 字段、复用 `cadence.http` / `cadence.html` / `cadence.crypto` 与 `v1:` 逻辑键，使生成视频源在**现网零改动客户端**上开箱即用，并与在途 Item 56 实现绝对零文件冲突。
3. **绝不引入 Android Dalvik `.jar`、CPython `.py` 或 WebView 嗅探**：对 1,723 个私有 `.jar`、172 个 `.py`、121 个自定义 `drpy2` JS 钩子与需要外部 VIP 解析/嗅探的站点，转换器如实分类写入 `conversion-report.md`，绝不靠破坏跨平台或安全红线换取虚高数字。
4. **绝不把真实第三方站点脚本提交进 Cadence 主仓**：主仓仅维护通用转换器与纯脱敏夹具；真实转换产物统一发布至独立公开扩展仓 `niancapy/cadence-extensions`。

## 下一步与验证命令

- **下一步**：由协调器并发派发 **Wave 1 Track A** 与 **Track B**（`antigravity` + `codex` 并行，零文件重叠）→ 合入后派发 **Track C**（CLI + 真实 QuickJS 联调 + `Makefile`）→ 进入 **Wave 2**（全量 `make verify`、独立 `REVIEW.md` 审计、实跑两仓转换并发布至 `niancapy/cadence-extensions`）。
- **本规划分支门禁**：删除旧的 `docs/plans/2026-12-26-tvbox-iptv-sources-integration-plan.md`、彻底删除 `%TEMP%\cadence-vod-parse-survey`、校验全仓相对 Markdown 链接 0 断链、`node scripts/rule-index.mjs check`、`git diff --check main..HEAD` 与 `git status --short`。
