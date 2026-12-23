# Keiyoushi → Cadence Spec v2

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
- `--source-dir` 指向含 `src/` 和 `lib-multisrc/` 的 Git 工作树。溯源字段使用其 HEAD，转换会读取当前磁盘文件。
- `--langs` 按商店源的语言标签精确筛选。省略时扫描全量。多源包以商店 source ID 区分，同语言的不同源也会各自输出。
- `--out-dir` 默认是 `dist/cadence-keiyoushi-repo`。使用新目录或空目录，生成完成后整体移入。真实站点产物请放在 Cadence 工作树外。
- `--verify-only` 重读索引和全部收录脚本，核对相对路径、ID 唯一性、清单、导出和 SHA-256。单脚本命令名为 `cadence-plugin-check`，也可直接用 Node 执行上面的入口。

## 覆盖与边界

`index.v2.json` 的每个条目对应一个 `plugins/<id>.js`。脚本使用 `cadence.http`、`cadence.html.parse` 和 `cadence.crypto`。作品与章节使用同源路径的 `k1:` 逻辑键，取图时为每页创建独立的请求头对象。

`conversion-report.json` 记录每个源的结果、上游目录、语言、源 ID、主题和诊断位置。`conversion-report.md` 给出相同批次的可读摘要。统计按源拆分，`passedPackages` 为至少有一个源通过的扩展包数。中文分别统计 `zh`、包含变体的 `zh-*` 和源码目录 `src/zh/`。阻塞计数按首次命中原因归类。

- Tier 1 复用 HTML、Blogger Feed、JSON API 和 SvelteKit 模板。主题配置集中在 `engines/multisrc/index.mjs`。支持 Madara、MangaThemesia、ZeistManga、MangaCatalog、Keyoapp、GalleryAdults、YiiManga、FoolSlide、PizzaReader、WPComics、ZinMangaArt、Masonry、YiiMadara、CrunchyScanSt、UzayManga、MCCMS、SinMH、GoDa、DM5、Manga18、FMReader、MMRCMS、HeanCMS、Liliana。模板按子类的字面量参数调整选择器、目录、章节端点、日期和请求头。DM5 仅支持直接提供图片的阅读页。
- Tier 2 静态分析声明式请求、选择器、字段映射和简单表单，另按源码中的路由和 DTO 特征识别多语言 API。动态 Kotlin、任意拦截器或无法解析的自定义逻辑会进入人工适配清单。
- 原生图像重排、DRM、WebView、JNI 和二进制解密进入阻塞清单。示例包括当前上游的 GigaViewer、MangaBox、MangaHub 和 MMLook。MCCMS 按实际加密配置判断，Madara 按站点调用 WebView 的位置判断。
- 校验器用 `vm.Script` 解析脚本，禁用动态代码生成并限时加载，检查异步导出与清单，按原始字节生成摘要。仅对本工具生成或已审阅的脚本使用该检查器。Node VM 适合契约测试，执行不受信任的外来脚本需要额外的进程隔离。
- 通过表示满足静态与加载契约。离线测试覆盖代表性 HTML 快照和 JSON 响应、路径防护、请求头与篡改拒绝。真实站点的可用性还受网页变更、区域、授权和反爬限制影响。
