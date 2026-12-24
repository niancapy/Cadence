# Keiyoushi 转换器 v1.2 → Cadence Spec v2.2

在仓库根目录用 Node.js 26 和 Git 运行。转换器只读上游 Gradle、Kotlin 和商店索引，运行与测试均使用 Node 内置模块。协议字段见 [Extension Spec v2](../../docs/architecture/subsystems/extension-spec-v2.md)。

## 批量生成

```powershell
node tools/keiyoushi-converter/cli.mjs --out-dir "$env:TEMP/cadence-keiyoushi-repo"
node tools/keiyoushi-converter/cli.mjs --verify-only --out-dir "$env:TEMP/cadence-keiyoushi-repo"
node tools/keiyoushi-converter/cadence-plugin-check.mjs "$env:TEMP/cadence-keiyoushi-repo/plugins/kei.zh.manhuawu.js"
node --test tools/keiyoushi-converter/test/*.test.mjs
```

默认下载官方 GZIP Protobuf 索引并浅克隆源码到临时目录，完成或失败时清理自动克隆。已有 Git 检出可直接离线运行。

```powershell
node tools/keiyoushi-converter/cli.mjs --index-pb ./index.pb --source-dir ./extensions-source --out-dir ./converted --langs zh,zh-Hans,zh-Hant,en
```

- `--index-pb` 接受本地文件或 HTTP(S) URL。使用同批次的索引与源码，以便核对源 ID、语言和版本。
- 从转换器 1.2.0 起，索引和脚本的插件版本在上游版本后追加转换器的数字版本（如 `1.6.1.1.2.0`）。客户端按数字段比较，上游版本相同时也能发现转换器更新。索引缺少源地址时支持 Gradle 的 `baseUrl { custom("…") }` 常量。
- `--source-dir` 指向含 `src/` 和 `lib-multisrc/` 的 Git 工作树。溯源字段使用其 HEAD，转换会读取当前磁盘文件。
- `--langs` 按商店源的语言标签精确筛选。省略时扫描全量。多源包以商店 source ID 区分，同语言的不同源也会各自输出。
- `--out-dir` 默认是 `dist/cadence-keiyoushi-repo`。使用新目录或空目录，生成完成后整体移入。真实站点产物请放在 Cadence 工作树外。
- `--verify-only` 重读索引和全部收录脚本，核对相对路径、ID 唯一性、清单、导出和 SHA-256。单脚本命令名为 `cadence-plugin-check`，也可直接用 Node 执行上面的入口。

## 覆盖与边界

`index.v2.json` 的每个条目对应一个 `plugins/<id>.js`。脚本使用 `cadence.http`、`cadence.html.parse` 和 `cadence.crypto`。作品与章节使用同源路径的 `k1:` 逻辑键，取图时为每页创建独立的请求头对象。

`conversion-report.json` 记录每个源的结果、上游目录、语言、源 ID、主题和诊断位置。`conversion-report.md` 给出相同批次的可读摘要。统计按源拆分，`passedPackages` 为至少有一个源通过的扩展包数。中文分别统计 `zh`、包含变体的 `zh-*` 和源码目录 `src/zh/`。阻塞计数按首次命中原因归类。

- Tier 1（`multisrc`）复用 [主题配置](engines/multisrc/index.mjs)，按子类字面量和白名单覆写调整请求、选择器及章节映射。MCCMS、MMLook 等模板可解码受支持的文本页表。
- Tier 2（`transpiled`，旧报告为 `declarative`）静态提取声明式路由、`HttpUrl.Builder`、表单及 JSON 请求体，允许列表、详情和页表分别使用 JSON 或 HTML。无法可靠映射的动态 Kotlin 逻辑进入人工适配清单。
- 通用转换未命中时，按源码目录、源语言和站点标识匹配 [38 个中文站点模板](engines/zh-templates/index.mjs)（`zh-template`）。咕咚漫画（`kutoon`）提供两个语言入口，本批共生成 39 个模板源。漫画柜的成人 Cookie 仅在该扩展的 `showR18Default` 为布尔值 `true` 时发送。
- 三类产物共用请求头过滤、逻辑键校验和脚本验证。支持的图片解密与重排由宿主按 `imageTransform`、`coverTransform` 在本机执行。需要 DRM、WebView 或反爬挑战的源仍归入阻塞清单。见[商店联调](../../client/test/e2e_converter_v11_quickjs_test.dart)和[图像变换回环](../../client/test/e2e_zh_v12_image_transform_quickjs_test.dart)。
- 仅从源类型唯一的无参成员覆写 `override fun headersBuilder()` 提取默认头。按同模块继承链识别 `ParsedHttpSource`、`HttpSource`、`KeiSource` 和当前 multisrc 主题的子类，支持 Unicode 和反引号类名、工厂内嵌套源类。带参重载、局部声明和辅助客户端的覆写不参与默认头绑定。
- 默认头支持直接调用链和 `apply` 块内无条件的常量写入。常量 Cookie 仅允许语言设置。识别出的成人偏好只在插件存储中 `showR18Default` 为布尔值 `true` 时随同源接口请求发送。覆写冲突或归属不明、其他 Cookie 写入、无法解析的 `headersBuilder` 条件或动态头值归入 `custom_interceptor_or_protocol`。
- 主题页图覆写必须能唯一绑定到声明，且由选中节点直接用 `attr` 或 `absUrl` 提供完整地址。同名重载、拼接、插值和回退表达式归入 `custom_kotlin_override`。扫描按 `fun` 后的声明名识别，支持反引号和不同修饰符顺序。
- 分页前应读取首页元数据和下一页所需参数。Node 快照宿主与 Flutter 同样只保留最近 8 份可查询文档。MangaHub 在调用宿主前将无填充 Base64URL 补齐为标准 Base64。
- 校验器用 `vm.Script` 解析脚本，禁用动态代码生成并限时加载，检查异步导出与清单，按原始字节生成摘要。仅对本工具生成或已审阅的脚本使用该检查器。Node VM 适合契约测试，执行不受信任的外来脚本需要额外的进程隔离。
- 通过表示满足静态与加载契约。离线测试覆盖代表性 HTML 快照和 JSON 响应、路径防护、请求头与篡改拒绝。真实站点的可用性还受网页变更、区域、授权和反爬限制影响。
