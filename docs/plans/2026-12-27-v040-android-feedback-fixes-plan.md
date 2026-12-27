# Android `v0.4.0` 真机四项反馈全链路源码审计与零重叠并行施工计划（2026-12-27）

> 基于主人在 Android 真机实测 `v0.4.0`（`fc3117f8`）后的 4 项反馈及 2 张实机截图，经逐行源码审计、GitHub Actions 发布日志取证与远端扩展仓/API 实网探测后形成的源码级根因诊断与零文件重叠四轨并行施工计划；全部轨道合入、完成全量 `make verify` 与独立 [REVIEW.md](../../REVIEW.md) 终审并发布下一正式版后归档，不留临时草稿。

- **目标与验收标准**：
  1. **根治双截图暴露的显示异常与全仓表单标签裁切/穿线**：
     - 彻底消除截图 1（「同步服务器与昵称」底部弹层）中 `AppleGroupedSection` 内 `TextField` 浮动标签被圆角卡片 `Clip.antiAlias` 裁切上半截、被 `AppleHairlineDivider` 横向穿过，以及全仓同类 4 个文件 9 处分组输入框与 4 个文件 11 处独立灰底浮动标签输入框的视觉缺陷；
     - 彻底消除截图 2（「扩展 → 扩展库」筛选条）中 `Cadence Keiyoushi C` 芯片文字超长无省略号、右边界被生硬裁断、与右侧计数紧贴拥挤的问题；
     - 沉淀统一 Apple HIG `AppleGroupedTextField` 与独立表单静态标签规范，亮/暗模式、320dp–390dp 窄屏、1.3× 大字号与软键盘弹出均 0 裁切、0 穿线、0 溢出。
  2. **在设置「关于与数据」新增 Apple HIG「检查更新」与版本真源防漂移**：
     - 消除 [settings_hub_page.dart](../../client/lib/features/settings/settings_hub_page.dart) 两处硬编码过期版本 `v0.3` 漂移，引入 [app_config.dart](../../client/lib/core/config/app_config.dart) 版本真源与 `pubspec.yaml` 自动化双向一致性测试；
     - **零新增第三方依赖**（复用现有 `dio` + 轻量 `MethodChannel('cadence/external_url')` 原生 HTTPS 外链通道），调用 `https://api.github.com/repos/niancapy/Cadence/releases/latest` 执行 SemVer 比较、按平台匹配官方产物名（`cadence-*-android-universal.apk` / `cadence-*-windows-x64.zip`）、展示 Apple HIG 更新详情弹层（下载/发布页/复制链接）并覆盖离线/超时/限流中文化兜底与防重入。
  3. **永久根治 Android 跨版本更新「安装冲突」**：
     - 向主人明确实证：`applicationId`（`dev.cadence.cadence_client`）历次版本 100% 一致，真正根因是仓库尚未配置 4 个 `ANDROID_*` Secrets，导致 GitHub Actions `v0.3.0` 与 `v0.4.0` 临时 Runner 生成了不同随机 `debug.keystore` 证书；
     - 硬化 [.github/workflows/release.yml](../../.github/workflows/release.yml) 正式 `v*` 标签签名硬门禁（缺 Secret 立即 fail fast，绝不再静默产出随机 debug 签名正式包），补齐 [build.gradle.kts](../../client/android/app/build.gradle.kts) 本地可选持久化签名与 [.gitignore](../../.gitignore) 防误提交规则，并由主人/协调器安全配置持久化 Secrets，彻底杜绝未来覆盖升级冲突。
  4. **根治「内置源只见 32 个视频、1,243 个漫画源消失且显示假 Keiyoushi 名称」重大 P0**：
     - 引入官方仓专属 HTTPS CDN 传输镜像回退（`raw.githubusercontent.com` → `cdn.jsdelivr.net/gh/niancapy/cadence-extensions@main/...`，逻辑 `repoUrl` 不变、严守 HTTPS 与全量 SHA-256 验签、绝不改写任意第三方仓）；
     - 消灭 `DefaultExtensionRepoSeeder` 静默吞错黑洞，提供种子化实时状态、失败柔和提示横幅、同会话一键重试与「一键恢复官方扩展仓」入口；
     - 消除 `_syncEnablement` 对 1,276 个扩展的 1,276 次串行 Android DataStore I/O 瓶颈；
     - 修正官方仓命名映射（无论单仓/双仓均绝不再把纯视频仓误标为 `Cadence Keiyoushi Converted Repo`），默认首启收口为全量官方仓 `index.v2.json`（一仓囊括全部 1,243 漫画 + 33 影视，彻底消除 32 个视频源重复 2 份的混乱），老用户已订 `video-index.v2.json` 无损兼容且自动补齐缺失的 `index.v2.json`。
  5. **零新增依赖**：不改动 `client/pubspec.yaml` 依赖段，`client/pubspec.lock` 保持 **0 字节变更**。
- **当前状态**：分支 `念念/plan-v040-android-feedback`（基于 `v0.4.0` @ `fc3117f8`）；本规划分支仅新增本计划文档，零业务代码与 `pubspec.*` 改动。

## 进度

- [x] 阅读 [AGENTS.md](../../AGENTS.md)、[LESSONS.md](../../LESSONS.md)、[架构不变量](../architecture/invariants.md) 与路径规则索引 `node scripts/rule-index.mjs for client/`。
- [x] 逐像素审阅两张 Android 真机截图（截图 1：「同步服务器与昵称」底部表单；截图 2：「扩展 → 扩展库」`Cadence Keiyoushi C` + `共 32 个` 纯视频列表）。
- [x] 完成四项问题的全链路源码实查、GitHub Actions `v0.3.0`/`v0.4.0` 签名指纹取证、远端 `niancapy/cadence-extensions` 全部 1,276 条插件逐字段校验及 jsDelivr CDN SHA-256 实测验证。
- [x] 冻结跨轨接口契约、Wave 1 四轨 100% 零文件重叠归属表、Wave 2 极薄接线点与自动化回归门禁。
- [ ] **Wave 1 · Track A（并行）**：Apple HIG 统一表单输入框组件（`AppleGroupedTextField` / `AppleStandaloneTextField`）+ 全仓 8 个文件 20 处输入框全面迁移 + 几何边界回归测试。
- [ ] **Wave 1 · Track B（并行）**：`AppConfig` 版本真源 + `AppUpdateService` + 零依赖 `cadence/external_url` 原生通道（Android/Windows）+ 设置「检查更新」与更新详情弹层 + 离线单测。
- [ ] **Wave 1 · Track C（并行）**：`.github/workflows/release.yml` 正式 tag 签名硬门禁 + `build.gradle.kts` 本地签名支持 + `.gitignore` / `README.md` + 静态门禁测试。
- [ ] **Wave 1 · Track D（并行）**：官方仓 `raw → jsDelivr` 传输镜像回退 + `readAllEnablements()` 批量读取 + 种子状态可视化/重试/一键恢复 + 命名修正 + 扩展库芯片条省略与渐变淡出 + 离线单测。
- [ ] **Wave 2 · 集成收口与发版**：合并 Track A/B/C/D → 极薄接线（`main.dart`、文档、`Makefile`）→ 全量 `make verify` → 独立只读 [REVIEW.md](../../REVIEW.md) 终审 → 主人/协调器安全写入 4 个 `ANDROID_*` Secrets → 升版并打标发版。

---

## 一、四项反馈 + 双实机截图的源码级实锤诊断

### 1.1 问题一：显示异常 — 截图 1 表单裁切/穿线 + 截图 2 芯片硬裁切 + 全仓地毯式排查

#### A. 截图 1（「同步服务器与昵称」底部弹层）精确根因

1. [cadence_theme.dart](../../client/lib/theme/cadence_theme.dart#L1059-L1079) 的全局 `inputDecorationTheme` 配置了 `border: OutlineInputBorder(borderSide: BorderSide.none)` 与 `enabledBorder: OutlineInputBorder(borderSide: BorderSide.none)`。
2. 在 Material 3 中，**`OutlineInputBorder` 会将浮动 `labelText` 垂直居中定位在输入框顶边 `y = 0` 上**（上半截超出容器顶边，下半截落在容器内）。
3. [AppleGroupedSection](../../client/lib/theme/apple_hig_widgets.dart#L118-L128) 使用 `Material(borderRadius: BorderRadius.circular(14), clipBehavior: Clip.antiAlias)` 包裹子项，并在相邻子项之间直接插入 `AppleHairlineDivider`。
4. 当表单页直接将裸 `TextField(decoration: InputDecoration(filled: false, labelText: ...))` 放进 `AppleGroupedSection` 时必然触发三重视觉崩坏：
   - **首项裁切**：第 1 个输入框（「同步服务器地址」）浮动标签越出 `y = 0`，上半截被 `Material(clipBehavior: Clip.antiAlias)` 沿卡片顶部硬生生截断；
   - **分割线穿字**：第 2、3 个输入框（「默认昵称」等）紧接在 `AppleHairlineDivider` 下方，浮动标签正好跨在 `y = 0` 上，被 0.5px 灰色发丝分割线拦腰穿过；
   - **聚焦蓝框违和**：聚焦时继承全局 `focusedBorder: OutlineInputBorder(width: 1.5)`，在白色圆角分组卡片内部套出突兀圆角蓝框，破坏 Apple HIG Inset Grouped 一致性。

#### B. 全仓表单输入框地毯式排查清单（精确到文件与行号）

经全量扫描 `client/lib/**/*.dart` 所有 `AppleGroupedSection`、`InputDecoration`、`TextField`、`TextFormField`、`labelText`：

| 严重度 | 文件与精确行号 | 场景与字段 | 实查问题 |
| --- | --- | --- | --- |
| **P0 致命（截图 1 现场）** | [space_cards.dart](../../client/lib/features/home/widgets/space_cards.dart#L168-L199) | `SyncConnectionDialog`：`同步服务器地址`（L183）、`默认昵称`（L195） | `AppleGroupedSection` 内直放裸 `TextField(filled: false, labelText: ...)` → 首项顶部被圆角裁切、次项被分割线横穿。 |
| **P0 致命（同款必现）** | [room_modals.dart](../../client/lib/features/rooms/widgets/room_modals.dart#L138-L186) | `CreateRoomDialog`：`房间名（可选）`（L153）、`房间描述（可选）`（L170）、`你的昵称`（L181） | 完全相同的 `AppleGroupedSection` + 裸 `TextField(filled: false, labelText: ...)`，首项裁切、第 2/3 项被分割线穿过。 |
| **P0 致命（同款必现）** | [room_modals.dart](../../client/lib/features/rooms/widgets/room_modals.dart#L301-L335) | `JoinRoomDialog`：`6 位邀请码 / 房间码`（L321）、`你的昵称`（L331） | 同款首项裁切 + 次项分割线穿字；且首项默认 `autofocus: true`，刚弹出键盘即立刻露出裁切态。 |
| **P0 致命（同款必现）** | [party_room_sheets.dart](../../client/lib/features/rooms/widgets/party_room_sheets.dart#L423-L457) | `PartyRoomManagementPanel._buildSettingsSection`：`房间名`（L436）、`房间描述（可选）`（L453） | 同款首项裁切 + 次项分割线穿字（多人房设置页因自带初始房间名，一打开即 100% 触发浮动裁切）。 |
| **P1 明显瑕疵** | [plugin_hub_sheet.dart](../../client/lib/features/home/widgets/plugin_hub_sheet.dart#L1203-L1213) | `_AddSubscriptionDialog`：`仓库地址`（L1209） | 虽在卡片外，但受全局 `filled: true` + `OutlineInputBorder(borderSide: BorderSide.none)` 影响，聚焦/有值时标签骑在灰底框顶边半浮半陷。 |
| **P1 明显瑕疵** | [hot_promote_sheet.dart](../../client/lib/features/watch_room/widgets/hot_promote_sheet.dart#L149-L162)、[L260-L273](../../client/lib/features/watch_room/widgets/hot_promote_sheet.dart#L260-L273)、[L364-L378](../../client/lib/features/watch_room/widgets/hot_promote_sheet.dart#L364-L378) | `HotPromotePanel`：`房间名（可选）`、`房间描述（可选）`、`同步服务器地址`、`显示昵称` | `isDense: true` 叠加全局无边框 `OutlineInputBorder`，浮动标签压在灰底顶边，其中 L364/L372 仅有 `SizedBox(height: 10)` 间距，大字号下易与上方控件贴撞。 |
| **P1 明显瑕疵** | [comic_reader_hud.dart](../../client/lib/features/comic/widgets/comic_reader_hud.dart#L1922-L1942)、[L2149-L2168](../../client/lib/features/comic/widgets/comic_reader_hud.dart#L2149-L2168) | 漫画热升级与嵌入式多人房设置：`房间名（可选）`、`多人房描述（可选）`、`房间名`、`房间描述（可选）` | 同上，且 L2149/L2160 初始即填充现有房间名，一展开即触发标签骑跨无边框灰底顶边。 |
| **P1 明显瑕疵** | [guoapp_import_sheet.dart](../../client/lib/features/plugins/widgets/guoapp_import_sheet.dart#L1046-L1121) | 小果源导入：`模块包 HTTPS 链接`、`manifest.json`、`main.js`、`本机 .zip 文件路径` | 同上；多行代码块输入（`manifest.json`/`main.js`）设 `alignLabelWithHint: true` 后，有内容时浮动标签同样骑在无边框灰底上边缘。 |
| **P0 致命（截图 2 现场）** | [extensions_tab_view.dart](../../client/lib/features/plugins/widgets/extensions_tab_view.dart#L1203-L1286) | `_ExtensionsStickyFilterBar` 仓库 `FilterChip`（L1239-L1256） | 直接渲染 `${displayName} (${pluginCount})` 且无 `maxWidth`、无 `TextOverflow.ellipsis`、无滚动淡出遮罩；390dp 屏下超长名称被 `Expanded(SingleChildScrollView)` 硬裁成 `Cadence Keiyoushi C` 并切掉右圆角边框。 |

> **已核查正常、无需改动**：`AppleSearchField`（[apple_hig_widgets.dart:464](../../client/lib/theme/apple_hig_widgets.dart#L464)）、`ExtensionReposPanel` URL 输入框（[extension_repos_sheet.dart:378,414](../../client/lib/features/plugins/widgets/extension_repos_sheet.dart#L378)）、`comic_pin_bubble_layer.dart:338`、`duo_reaction_widgets.dart:149`、`watch_bottom_controls.dart:486`（均使用纯 `hintText` 而非 `labelText`）。`showCadenceFormModal` 已通过 `cadenceExtraBottomClearance` 兼顾 Android 3 键导航栏与软键盘 `viewInsets.bottom`。

---

### 1.2 问题二：设置内新增「检查更新」与版本真源审计

1. **已发现现网版本号漂移 Bug**：
   - [client/pubspec.yaml](../../client/pubspec.yaml#L4) 当前为 `version: 0.4.0+2`；
   - [settings_hub_page.dart](../../client/lib/features/settings/settings_hub_page.dart#L187) 与 [L1008](../../client/lib/features/settings/settings_hub_page.dart#L1008) 却仍硬编码写死 `'Cadence v0.3 · ...'` 与 `trailingText: 'v0.3'`！全仓 [client/lib/core/config/app_config.dart](../../client/lib/core/config/app_config.dart) 尚无应用版本常量与更新检查服务。
2. **依赖与外链能力核查**：
   - [client/pubspec.yaml](../../client/pubspec.yaml) 已包含 `dio: ^5.7.0`，**未引入** `url_launcher` 或 `package_info_plus`；
   - 仓内已有原生 `MethodChannel` 成熟范式（[desktop_window_chrome_controller.dart](../../client/lib/core/platform/desktop_window_chrome_controller.dart) + [flutter_window.cpp](../../client/windows/runner/flutter_window.cpp)），因此可在**零新增第三方依赖**前提下，通过 ~35 行 Kotlin/C++ 补齐 `cadence/external_url` 通道（仅允许 `https://` URL，Android 用 `Intent(ACTION_VIEW)`、Windows 用 `ShellExecuteW`，其余平台/异常优雅降级为复制链接并提示）。
3. **GitHub Releases API 与命名规范核实**：
   - [scripts/release-naming.mjs](../../scripts/release-naming.mjs#L42-L58) 与 [.github/workflows/release.yml](../../.github/workflows/release.yml) 冻结客户端产物命名：
     - Android 通用包：`cadence-<version>-android-universal.apk`
     - Windows 客户端：`cadence-<version>-windows-x64.zip`
   - 今日实测 `GET https://api.github.com/repos/niancapy/Cadence/releases/latest` 返回 HTTP 200，`tag_name: "v0.4.0"`，资产列表完整包含 `cadence-v0.4.0-android-universal.apk`、`cadence-v0.4.0-windows-x64.zip` 与 `SHA256SUMS.txt`。

---

### 1.3 问题三：安卓更新提示「安装冲突」精确根因实查（100% 取证实锤）

> **给主人的明确答复：不是 `applicationId` 变了——包名一直都是同一个 App（`dev.cadence.cadence_client`），版本号也正常递增；冲突的唯一原因是 GitHub Actions 仓库尚未配置持久化正式签名 Secrets，导致 `v0.3.0` 与 `v0.4.0` 分别用了两台临时 CI 机器随机生成的不同 `debug.keystore` 签名证书！**

| 核查维度 | 精确取证来源 | 实查结果 |
| --- | --- | --- |
| **`applicationId` / `namespace` / `label`** | `git log -p -- client/android/app/build.gradle.kts client/android/app/src/main/AndroidManifest.xml` | 自初始提交 `2550c2fc` 至 `v0.4.0`（`fc3117f8`）**从未修改过**：`namespace = "dev.cadence.cadence_client"`、`applicationId = "dev.cadence.cadence_client"`、`android:label="Cadence"`。 |
| **`versionCode` / `versionName`** | `git log -p -- client/pubspec.yaml` | 正常单调递增：`v0.3.0` 为 `0.3.0+1`（`versionCode=1`），`v0.4.0` 为 `0.4.0+2`（`versionCode=2`）。 |
| **GitHub Actions Secrets** | `gh secret list -R niancapy/Cadence` | **空列表（0 个 Secrets）**——`ANDROID_KEYSTORE_BASE64`、`ANDROID_KEYSTORE_PASSWORD`、`ANDROID_KEY_ALIAS`、`ANDROID_KEY_PASSWORD` 全部未配置。 |
| **CI 静默降级逻辑** | [.github/workflows/release.yml](../../.github/workflows/release.yml#L133-L135) + [build.gradle.kts](../../client/android/app/build.gradle.kts#L35-L38) | 四项 Secret 全空时，工作流仅打印 `::warning::` 并直接沿用 Gradle `signingConfigs.getByName("debug")`；每次 `ubuntu-latest` 临时 Runner 启动时自动随机生成全新 `debug.keystore`。 |
| **`v0.3.0` 实际证书指纹** | GitHub Actions Run `51958640654` / Job `160646661488` `apksigner verify` 日志 | `CN=Android Debug`；**SHA-256 = `e22776fbd1bfefd86be4bdd69933388ee90c46d30f7c1d3ec3d1503b7b982b77`** |
| **`v0.4.0` 实际证书指纹** | GitHub Actions Run `52071412260` / Job `161006934411` `apksigner verify` 日志 | `CN=Android Debug`；**SHA-256 = `d878eb7d86c93b15c47820ca8b4debecec8e69226273474ca50603cdd05dd558`** |

- **Android 系统判定机制**：同 `applicationId`（`dev.cadence.cadence_client`）但签名证书 SHA-256 不一致 → `PackageManager` 抛出 `INSTALL_FAILED_UPDATE_INCOMPATIBLE`，手机端弹出「安装冲突 / 软件包与现有软件包存在冲突」。
- **一次过渡说明**：从随机 debug 签名切换到持久化 Release 签名的**首个正式签名版**（例如 `v0.4.1`）需要最后一次手动卸载旧 `v0.4.0` 包；**从该版本起，所有后续版本永久使用同一证书，彻底支持原位无缝覆盖更新，不再冲突、不丢本机数据**。

---

### 1.4 问题四 + 截图 2 重大 P0：「内置源去哪了 / 为什么只剩 32 个视频、1,243 个漫画源全部消失」深度实查

#### A. 远端 `niancapy/cadence-extensions` 实网内容与客户端校验核实

今日实测远端两个索引文件（均返回 HTTP 200）：

| 索引 URL | 原始体积 / 传输体积 | 总扩展数 | 漫画源（安全 / 18+） | 影视源（安全 / 18+） | `repo.name` 原始值 | 逐条按客户端 Dart 校验结果 |
| --- | --- | ---: | --- | --- | --- | --- |
| `.../index.v2.json` | `947,973 B`（raw gzip `112 KB` / jsDelivr br `105 KB`） | **1,276** | **1,243**（安全 **844** / 18+ **399**，全部来自 `keiyoushi`） | **33**（安全 **32** / 18+ **1** `vod.zh.ckzy`，来自 `youhunwl/TVAPP` & `awesome-zhuiju-free` 探活转化） | `"Cadence Keiyoushi Converted Repo"` | **0 失败**（`PluginManifest.validated`、`comicId`、`comicText`、`pluginHttpUri`、Schema 全通） |
| `.../video-index.v2.json` | `17,659 B`（比全量仓小 **54 倍**） | **33** | **0** | **33**（与上表 33 个影视源**完全重复**，安全 **32** / 18+ **1**） | `"Cadence Keiyoushi Converted Repo"`（`--merge-into` 原样拷贝！） | **0 失败** |

> **附注关于主人提及的其他源**：`keiyoushi`（1,243 漫源）与 `youhunwl/TVAPP` + `awesome-zhuiju-free`（探活筛选后 33 个直链影源）**已经全部转化在 `index.v2.json` 中**；`guoapp` 小果源已作为原生兼容引擎集成在客户端（支持 HTTPS 仓库订阅、ZIP 链接/本地文件/源码粘贴导入），出于主仓洁净与版权红线未内置第三方小果盗版站点包。

#### B. 为什么截图 2 真机上只看到 `共 32 个` 视频源、1,243 个漫画源全消失且芯片写着 `Cadence Keiyoushi C`？（5 项叠加根因）

1. **铁证确认 `index.v2.json` 未订阅成功**：
   - 查看 [extensions_tab_view.dart](../../client/lib/features/plugins/widgets/extensions_tab_view.dart#L288-L346) 与 [L651-L653](../../client/lib/features/plugins/widgets/extensions_tab_view.dart#L651-L653)：右侧计数 `共 N 个` 的分母 `totalVisibleCount` 统计**全部已订阅仓库**的可见扩展并集（**不受任何芯片、语言或媒体筛选影响**）。
   - 截图 2 显示 **`共 32 个`**（而非 `32 / 876` 或 `32 / 908`）且列表全是影视源（三六零、牛牛 采集、采集、鸭鸭 采集），数学上 100% 证明：**客户端 `repositories` 中仅存在 `video-index.v2.json`（33 − 1 成人 = 32），而 `index.v2.json`（含 1,243 漫画 + 33 影视）压根没有订阅成功！**
2. **根因 4A — 中国大陆 5G 直连 `raw.githubusercontent.com` + 54× 体积差**：
   - 截图状态栏明确显示手机处于中国大陆双卡 5G/4G 网络。[default_extension_repos.dart](../../client/lib/core/plugin/default_extension_repos.dart#L11-L18) 仅硬编码直连 `raw.githubusercontent.com`，**零 CDN 镜像回退**（而 `index.v2.json` 内全部 1,243 个图标早已使用 `cdn.jsdelivr.net`）。
   - [plugin_repository_service.dart](../../client/lib/core/plugin/plugin_repository_service.dart#L181-L185) 默认 `Dio` `connectTimeout: 10s`、`receiveTimeout: 15s`。`index.v2.json`（解压后 948 KB / 传输 112 KB）在大陆 5G 访问 `raw.githubusercontent.com` 限速/丢包/连接重置时极易超时失败，而 54 倍更小的 `video-index.v2.json`（17.6 KB）仅数个 TCP 包侥幸成功！
   - 今日实测验证：`https://cdn.jsdelivr.net/gh/niancapy/cadence-extensions@main/index.v2.json` 返回 **HTTP 200（Brotli 仅 105 KB）**，且通过相对路径 `./plugins/<id>.js` 下载漫画（`kei.all.ahrigallery...`）与视频（`vod.zh.site-6b9e15`）脚本均返回 HTTP 200 且 **SHA-256 100% 匹配**！
3. **根因 4B — `DefaultExtensionRepoSeeder` 静默吞错黑洞 + 同会话零重试入口**：
   - [main.dart](../../client/lib/main.dart#L231-L237) 调用 `await const DefaultExtensionRepoSeeder().seedIfNeeded(...)` 后**直接丢弃了返回值 `DefaultRepoSeedReport`**。
   - `index.v2.json` 失败后：界面无任何提示、仓库管理页不展示缺失的官方仓、顶栏刷新钮（`checkForUpdates`）与仓库管理页「全部刷新」（`refreshAllRepositories`）都**只遍历已成功订阅的仓库**——无论点多少次刷新都永远不会重试失败的 `index.v2.json`！
4. **根因 4C — `_syncEnablement` 1,276 次串行平台通道 I/O 雪崩**：
   - [plugin_hub_controller.dart](../../client/lib/features/plugins/plugin_hub_controller.dart#L1833) 在 `subscribeRepository` 与冷启动 `loadSavedRepositories` 时调用 `_syncEnablement(manifests)`（[L1330-L1347](../../client/lib/features/plugins/plugin_hub_controller.dart#L1330-L1347)），对 1,276 个扩展逐个 `await _storage.getString('plugin.enabled:$id')`——在 Android 上触发 **1,276 次串行 DataStore 平台通道调用**，冷启和首次订阅 `index.v2.json` 极其缓慢且增加中途退出/失败概率。
5. **根因 4D — 单仓失灵的消歧逻辑造就「假 Keiyoushi」误导**：
   - 远端 `video-index.v2.json` 的 `repo.name` 被写成 `"Cadence Keiyoushi Converted Repo"`（却不含 1 个漫画源）；
   - [default_extension_repos.dart](../../client/lib/core/plugin/default_extension_repos.dart#L49-L78) 的 `resolveDisplayName` 仅在**两仓同时存在**时才追加 `（纯视频）`。当 `index.v2.json` 失败仅剩 `video-index.v2.json` 时，它把纯视频仓原样显示成 `Cadence Keiyoushi Converted Repo`（又被硬裁成 `Cadence Keiyoushi C`），彻底误导用户以为 Keiyoushi 全量仓的 1,243 漫画全丢了。
6. **根因 4E — 双仓内置重复 + 「内容源」空屏认知落差**：
   - 同时种子化 `index.v2.json`（1,243 漫 + 33 影）与 `video-index.v2.json`（同 33 影）会导致 32 个视频源重复出现两遍（64 行）；同时「扩展」默认打开「内容源」空页（Spec v2 按需零自动装脚本），缺少清晰展示「官方仓已就绪（含 X 漫 + Y 影），去扩展库按需安装」的直觉引导。

---

## 二、总体技术方案与冻结跨轨契约

### 2.1 Track A 冻结契约：Apple HIG 统一表单输入框（`apple_hig_widgets.dart`）

```dart
/// 专用于 `AppleGroupedSection` 内部的标准 Apple HIG 表单输入行：
/// - 静态顶部小标题（12.5px w500，失焦 onSurfaceVariant / 聚焦 primary），永不浮动越界、永不被圆角裁切、永不被发丝线穿过；
/// - 内部 TextField 强制 InputBorder.none + filled: false，消除分组卡片内突兀蓝框；
/// - `fieldKey` 直接透传至内部 `TextField(key: fieldKey)`，100% 兼容既有 Widget 测试定位与 enterText；
/// - 内置 errorText 红字反馈与 16px 水平 / 10px 垂直内边距，兼顾亮暗模式与 1.3× 大字号无溢出。
class AppleGroupedTextField extends StatefulWidget {
  final Key? fieldKey;
  final TextEditingController controller;
  final FocusNode? focusNode;
  final String label;
  final String? hintText;
  final String? helperText;
  final String? errorText;
  final bool enabled;
  final bool autofocus;
  final int? maxLength;
  final int? minLines;
  final int maxLines;
  final TextInputType? keyboardType;
  final TextCapitalization textCapitalization;
  final List<TextInputFormatter>? inputFormatters;
  final TextStyle? style;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  // ...
}

/// 专用于非 `AppleGroupedSection` 的独立表单输入组件（弹窗/侧栏/小果多行导入）：
/// 在灰底圆角输入框正上方渲染清晰静态标签，内部 `TextField` 使用 `floatingLabelBehavior: FloatingLabelBehavior.never`
/// 与仅 `hintText`，彻底杜绝浮动标签骑跨无边框灰底上边缘。
class AppleStandaloneTextField extends StatelessWidget {
  // 同等透传 fieldKey / controller / hintText / helperText / errorText / minLines / maxLines / style / onChanged / onSubmitted
}
```

### 2.2 Track B 冻结契约：版本真源 + 离线可测更新检查 + 零依赖外链通道

1. **`AppConfig`**（[app_config.dart](../../client/lib/core/config/app_config.dart)）：
   - `static const String appVersion = String.fromEnvironment('CADENCE_APP_VERSION', defaultValue: '0.4.0');`
   - `static String get displayVersion => appVersion.startsWith('v') ? appVersion : 'v$appVersion';`
   - `static const String githubReleasesLatestApiUrl = 'https://api.github.com/repos/niancapy/Cadence/releases/latest';`
   - `static const String githubReleasesPageUrl = 'https://github.com/niancapy/Cadence/releases/latest';`
2. **`AppUpdateService`**（`client/lib/core/update/app_update_service.dart`）：
   - 公开模型：`AppReleaseAsset`、`AppReleaseInfo`、`AppUpdateCheckStatus`（`upToDate` / `updateAvailable` / `error`）、`AppUpdateCheckResult`；
   - 静态工具：`int compareSemanticVersions(String a, String b)`（支持可选 `v` 前缀、忽略 `+build`、严格遵守 SemVer 2.0.0 pre-release 排序）；
   - 静态匹配：`AppReleaseAsset? matchAssetForPlatform(List<AppReleaseAsset> assets, TargetPlatform platform)`：
     - `TargetPlatform.android` → 匹配 `^cadence-.+-android-universal\.apk$`；
     - `TargetPlatform.windows` → 匹配 `^cadence-.+-windows-x64\.zip$`；
   - 安全校验：仅放行 `https://github.com/` 与 `https://objects.githubusercontent.com/` 下载/发布链接；
   - 防并发重入：`Future<AppUpdateCheckResult> checkForUpdate()` 在途时复用同一 `Future`，超时 `connectTimeout: 8s` / `receiveTimeout: 10s`，所有 Dio/HTTP 错误映射为清晰中文提示（含 403/429 限流提示与 Release 页面回退链接）。
3. **`ExternalUrlLauncher`**（`client/lib/core/platform/external_url_launcher.dart`）：
   - `static const MethodChannel _channel = MethodChannel('cadence/external_url');`
   - `Future<bool> openHttpsUrl(String url)`：先做严格 `Uri` 校验（仅 `https`、非空 host、无控制字符/userinfo），再调原生 `openUrl`；原生端 Android（`MainActivity.kt`）用 `Intent(Intent.ACTION_VIEW, Uri.parse(url))`、Windows（`flutter_window.cpp`）用 `ShellExecuteW(nullptr, L"open", ...)`；通道缺失或失败返回 `false`，由 UI 自动降级复制链接并提示。

### 2.3 Track C 冻结契约：Android 持久化签名门禁

- [.github/workflows/release.yml](../../.github/workflows/release.yml) `build-android` 签名步：
  - 判定 `is_tag_release`（`github.event_name == 'push' && startsWith(github.ref, 'refs/tags/v')`）；
  - 当 `is_tag_release == true` 且任一 `ANDROID_KEYSTORE_BASE64` / `ANDROID_KEYSTORE_PASSWORD` / `ANDROID_KEY_ALIAS` / `ANDROID_KEY_PASSWORD` 缺失时，**立即 `exit 1` 失败中止**，永久禁止正式 Tag 产出随机 debug 签名包；
  - 仅在 `workflow_dispatch` 手动预演且四项全空时允许回退 debug 签名并打 `::warning::`；
  - 若仓库 Variable `ANDROID_EXPECTED_CERT_SHA256` 非空，在 `apksigner verify --print-certs` 后自动比对实际证书 SHA-256，不一致立即报错中止，防密钥误配！
- [client/android/app/build.gradle.kts](../../client/android/app/build.gradle.kts)：
  - 自动探测未入库的 `client/android/key.properties`（字段 `storeFile`、`storePassword`、`keyAlias`、`keyPassword`），存在则配置正式 `signingConfigs.create("release")`，不存在时本地 `flutter run --release` 仍可回退 debug 签名。
- [.gitignore](../../.gitignore)：确保显式忽略 `client/android/key.properties`、`*.jks`、`*.keystore`。

### 2.4 Track D 冻结契约：内置官方源镜像降级 + 批量读 + 状态可见/重试 + 芯片修复

```mermaid
flowchart TD
    Boot["冷启 _initializeLibrary()"] --> Load["loadSavedRepositories()\nreadAllEnablements() 一次批量读 (<20ms)"]
    Load --> Seed["PluginHubController.runDefaultRepoSeeding()\n仅默认种子全量仓 index.v2.json"]
    Seed --> Fetch1["主源拉取 raw.githubusercontent.com\n(receiveTimeout 25s, gzip/br)"]
    Fetch1 -->|成功| Save["校验 Schema/Manifest + 落盘\n状态 -> ready"]
    Fetch1 -->|网络超时/连接中断| Fetch2["自动透明回退官方镜像\ncdn.jsdelivr.net/gh/niancapy/cadence-extensions@main/...\n(逻辑 repoUrl 保持不变)"]
    Fetch2 -->|成功| Save
    Fetch2 -->|仍失败| Fail["记录脱敏中文失败原因 (不写 seeded 标记)\n状态 -> failed"]
    Fail --> UI["ExtensionsTabView / ExtensionReposPanel\n显示柔和提示横幅 + [立即重试] 按钮\n(ExtensionReposPanel 另提供一键恢复官方仓)"]
```

1. **官方仓库收口、命名修正与透明镜像映射**（[default_extension_repos.dart](../../client/lib/core/plugin/default_extension_repos.dart)）：
   - `DefaultExtensionRepos.urls` 收口为 `[fullCatalogUrl]`（全量仓已完整包含 1,243 漫画 + 33 影视，彻底消除双仓 32 视频重复问题；`videoOnlyUrl` 常量保留以兼容已订阅老用户）；
   - 新增 `static List<Uri> transportCandidatesFor(Uri canonicalUri)`：
     - 当 `canonicalUri` 位于 `https://raw.githubusercontent.com/niancapy/cadence-extensions/main/<subpath>`（仅限官方仓前缀，拒绝 `..`/查询串/片段），按序返回 `[canonicalUri, Uri.parse('https://cdn.jsdelivr.net/gh/niancapy/cadence-extensions@main/<subpath>')]`；
     - 其余任意第三方仓库严格返回 `[canonicalUri]`，绝不擅自改写任何第三方域名；
   - 修复 `resolveDisplayName` 与新增 `shortChipLabel`：
     - `fullCatalogUrl`：无论单仓还是双仓共存，展示名统一为 **`Cadence 官方扩展仓`**（或两仓并存时 `Cadence 官方扩展仓（全量）`），短芯片名 **`官方扩展仓`**；
     - `videoOnlyUrl`：无论单仓还是双仓共存，展示名统一为 **`Cadence 官方影视仓（纯视频）`**，短芯片名 **`官方影视仓`**——彻底根除把纯视频仓误标成 `Cadence Keiyoushi Converted Repo` 的 P0 误导！
2. **传输回退与安全红线保持**（[plugin_repository_service.dart](../../client/lib/core/plugin/plugin_repository_service.dart)）：
   - 索引拉取（`_fetch`）与 Spec v2 脚本下载（`_download`）对官方仓依次尝试 `DefaultExtensionRepos.transportCandidatesFor(url)`，仅在网络层错误（`DioException` 连接/超时/5xx）时回退镜像；**逻辑 `repoUrl` 键不变，脚本字节仍严格执行 `sha256.convert(bytes) == manifest.sha256` 校验，任何篡改立即拒收**；
   - 将 `_dio` 默认 `receiveTimeout` 由 15s 适度放宽至 25s；
   - 新增 `Future<Map<String, Map<String, bool>>> readAllEnablements()`：先单次 `_storage.getKeys()` 过滤 `plugin.enabled:` 前缀，仅读取实际有用户开关记录的键，将 1,276 次串行 DataStore I/O 降至 **0–数次**。
3. **种子状态可视化、重试与芯片条修复**（`plugin_hub_controller.dart` + `extensions_tab_view.dart` + `extension_repos_sheet.dart` + `sources_tab_view.dart`）：
   - `PluginHubController` 新增 `DefaultRepoSeedState`（`idle` / `seeding` / `ready` / `failed` + `errorMessage`）与 `runDefaultRepoSeeding()`、`retryDefaultRepoSeeding()`、`restoreOfficialRepository()`（显式绕过 `seededUrlsStorageKey` 供用户一键恢复已删官方仓）；
   - `ExtensionsTabView`：
     - 仓库 `FilterChip` 使用 `shortChipLabel` + `ConstrainedBox(maxWidth: 180)` + `Text(maxLines: 1, overflow: TextOverflow.ellipsis)`，并在横向滚动条右侧叠加轻量 `ShaderMask` 渐变淡出，彻底消灭 `Cadence Keiyoushi C` 生硬截断；
     - 当 `defaultRepoSeedState.isSeeding` 显示轻量进度条；当 `defaultRepoSeedState.isFailed` 显示可关闭的柔和提示横幅 +「立即重试」按钮；
   - `ExtensionReposPanel`：展示官方仓失败横幅与「一键恢复官方扩展仓」按钮（当 `fullCatalogUrl` 未订阅时出现）；
   - `SourcesTabView`：未安装任何扩展但官方仓已有目录时，空态清晰展示「官方扩展仓已就绪（含 X 个漫画源、Y 个影视源），前往扩展库一键按需安装」。

---

## 三、零文件重叠四轨并行拆分（Wave 1 四轨并发 + Wave 2 合流发版）

```mermaid
flowchart LR
    Plan["本计划合入基线"] --> W1A["Wave 1 · Track A\nApple HIG 表单组件与\n全仓 20 处输入框修复"]
    Plan --> W1B["Wave 1 · Track B\n设置检查更新 + 版本真源 +\nAndroid/Windows 零依赖外链通道"]
    Plan --> W1C["Wave 1 · Track C\nAndroid 正式签名 CI 硬门禁 +\nbuild.gradle.kts + 文档"]
    Plan --> W1D["Wave 1 · Track D\n官方仓 CDN 镜像回退 + 批量读 +\n状态重试 + 命名修正 + 芯片条修复"]
    W1A --> W2["Wave 2 集成收口\nmain.dart 极薄接线 + 文档 +\n全量 make verify + REVIEW.md 终审 +\n配置 Secrets & 发版"]
    W1B --> W2
    W1C --> W2
    W1D --> W2
```

### 3.1 文件归属隔离表（Wave 1 四轨严格满足两两交集为 `∅`）

| 轨道 | 独占修改 / 新增文件清单 | 严禁触碰文件 | 独立验证命令 |
| --- | --- | --- | --- |
| **Wave 1 · Track A**<br>Apple HIG 表单输入框根治（截图 1 + 全仓 20 处） | • 修改：`client/lib/theme/apple_hig_widgets.dart`<br>• 修改：`client/lib/features/home/widgets/space_cards.dart`<br>• 修改：`client/lib/features/rooms/widgets/room_modals.dart`<br>• 修改：`client/lib/features/rooms/widgets/party_room_sheets.dart`<br>• 修改：`client/lib/features/home/widgets/plugin_hub_sheet.dart`<br>• 修改：`client/lib/features/watch_room/widgets/hot_promote_sheet.dart`<br>• 修改：`client/lib/features/comic/widgets/comic_reader_hud.dart`<br>• 修改：`client/lib/features/plugins/widgets/guoapp_import_sheet.dart`<br>• 新增：`client/test/features/theme/apple_hig_form_inputs_regression_test.dart` | 严禁触碰 `main.dart`、`cadence_theme.dart`、`settings_hub_page.dart`、`extensions_tab_view.dart`、`extension_repos_sheet.dart`、`pubspec.*` 及 B/C/D 轨任何文件 | `cd client && flutter analyze --no-pub && flutter test --no-pub test/features/theme/ test/features/rooms/ test/features/home/mihon_review_regressions_test.dart test/features/comic/ test/core/plugin/guoapp_review_r1_regressions_test.dart` |
| **Wave 1 · Track B**<br>设置「检查更新」+ 版本真源 + 原生外链通道 | • 修改：`client/lib/core/config/app_config.dart`<br>• 新增：`client/lib/core/update/app_update_service.dart`<br>• 新增：`client/lib/core/platform/external_url_launcher.dart`<br>• 修改：`client/android/app/src/main/kotlin/dev/cadence/cadence_client/MainActivity.kt`<br>• 修改：`client/android/app/src/main/AndroidManifest.xml`<br>• 修改：`client/windows/runner/flutter_window.cpp`<br>• 新增：`client/lib/features/settings/widgets/app_update_sheet.dart`<br>• 修改：`client/lib/features/settings/settings_hub_page.dart`<br>• 新增：`client/test/core/config/app_version_sync_test.dart`<br>• 新增：`client/test/core/update/app_update_service_test.dart`<br>• 新增：`client/test/features/settings/settings_check_update_ui_test.dart` | 严禁触碰 `main.dart`、`home_hub_page.dart`、`build.gradle.kts`、`pubspec.*` 及 A/C/D 轨任何文件 | `cd client && flutter analyze --no-pub && flutter test --no-pub test/core/config/ test/core/update/ test/features/settings/ test/features/rooms/rooms_and_split_settings_test.dart` |
| **Wave 1 · Track C**<br>Android 持久化签名门禁硬化与文档 | • 修改：`.github/workflows/release.yml`<br>• 修改：`client/android/app/build.gradle.kts`<br>• 修改：`.gitignore`<br>• 修改：`README.md`<br>• 新增：`scripts/release-workflow-signing.test.mjs` | 严禁触碰 `client/lib/**`、`client/android/app/src/**`、`pubspec.*` 及 A/B/D 轨任何文件；**严禁生成或提交任何密钥进仓库** | `node --test scripts/release-naming.test.mjs scripts/release-workflow-signing.test.mjs && node scripts/rule-index.mjs check` |
| **Wave 1 · Track D**<br>官方内置源 CDN 镜像回退 + 批量读 + 状态重试 + 芯片修复（截图 2 + 问题四） | • 修改：`client/lib/core/plugin/default_extension_repos.dart`<br>• 修改：`client/lib/core/plugin/plugin_repository_service.dart`<br>• 修改：`client/lib/features/plugins/plugin_hub_controller.dart`<br>• 修改：`client/lib/features/plugins/widgets/extensions_tab_view.dart`<br>• 修改：`client/lib/features/plugins/widgets/extension_repos_sheet.dart`<br>• 修改：`client/lib/features/plugins/widgets/sources_tab_view.dart`<br>• 修改：`client/test/core/plugin/default_extension_repos_test.dart`<br>• 修改：`client/test/e2e_v031_release_regressions_test.dart` & `client/test/features/plugins/apple_hig_redesign_regressions_test.dart`（同步 `DefaultExtensionRepos.urls` 断言）<br>• 新增：`client/test/features/plugins/extensions_chip_and_seed_ux_test.dart` | 严禁触碰 `main.dart`、`plugin_hub_sheet.dart`、`pubspec.*` 及 A/B/C 轨任何文件 | `cd client && flutter analyze --no-pub && flutter test --no-pub test/core/plugin/default_extension_repos_test.dart test/features/plugins/ test/e2e_v031_release_regressions_test.dart` |
| **Wave 2 · 集成收口、审阅与发版** | • 合并 Track A + B + C + D（0 冲突）<br>• 极薄接线：`client/lib/main.dart`（将 `_initializeLibrary()` 切换为 `await _pluginHub.runDefaultRepoSeeding(isCancelled: () => !mounted)`）<br>• 文档与门禁同步：`docs/architecture/subsystems/ui-design.md`、`docs/architecture/subsystems/extension-spec-v2.md`、`Makefile`（纳入 `scripts/release-workflow-signing.test.mjs`）<br>• 新增：`client/test/e2e_v041_android_feedback_test.dart`<br>• 发版前由主人/协调器安全写入 4 个 `ANDROID_*` Secrets → 同步升版 `client/pubspec.yaml` 与 `AppConfig.appVersion` | 不擅自 `git push`；不新增第三方依赖；`pubspec.lock` 零改动 | 全量 `make verify` + `node scripts/rule-index.mjs check` + 独立只读 [REVIEW.md](../../REVIEW.md) 终审 |

---

## 四、量化自动化回归测试矩阵（硬门禁）

### 4.1 Track A（表单与分组显示）
1. **截图 1 精确几何防回归**：在 `390×844` 与 `320×568` 视口、`textScaler: 1.3`、亮/暗双主题下渲染 `SyncConnectionDialog`、`CreateRoomDialog`、`JoinRoomDialog`、`PartyRoomManagementPanel`（设置页），断言：
   - 每个 `AppleGroupedTextField` 的静态标签 `Rect` **100% 落在所属 `AppleGroupedSection` 白色卡片 `Rect` 内部**（`labelRect.top >= cardRect.top + 4`），绝无顶部裁切；
   - 第 2/3 个输入框标签 `Rect` 与其上方 `AppleHairlineDivider` `Rect` **严格零相交**（`labelRect.top >= dividerRect.bottom + 4`）；
   - 全部 `fieldKey` 仍可直接被 `tester.enterText(find.byKey(...), ...)` 定位输入，验证错误提示完整展示、零 RenderFlex 溢出。
2. **独立表单输入框回归**：验证 `HotPromotePanel`、`_AddSubscriptionDialog`、`GuoappImportSheet`、`ComicReaderHud` 表单在空值与预填值下均无浮动标签压边与溢出。

### 4.2 Track B（检查更新与版本同步）
1. **`app_version_sync_test.dart`**：直接读取 `../pubspec.yaml` 顶层 `version:`，剥离 `+build` 后断言严格等于 `AppConfig.appVersion`（若未来发版漏改常量直接红灯拦截！）。
2. **`app_update_service_test.dart`**（100% 离线 mock `Dio`）：
   - SemVer 比较覆盖：`v0.4.0` vs `v0.4.0`、`v0.4.0+2` vs `v0.4.0`、`v0.4.1` vs `v0.4.0`、`v0.5.0` vs `v0.5.0-rc.1`、`v1.0.0` vs `v0.9.9`；
   - 平台资产自动匹配：Android 精准选中 `cadence-v0.5.0-android-universal.apk`，Windows 精准选中 `cadence-v0.5.0-windows-x64.zip`，未知平台回退 `html_url`；
   - 安全拦截：拒绝非 `https://github.com/` / `objects.githubusercontent.com` 的恶意下载链接；
   - 错误兜底与防重入：离线/超时/403 限流/404/畸形 JSON 全部返回脱敏中文提示，并发双点仅发起 1 次 HTTP 请求。
3. **`settings_check_update_ui_test.dart`**：验证「关于与数据」展示 `AppConfig.displayVersion`（不再出现 `v0.3`）、已是最新提示「当前已是最新版本」、有新版本弹出 `AppUpdateSheet` 并支持点击打开外链（mock `MethodChannel('cadence/external_url')`）与降级复制链接。

### 4.3 Track C（Android 签名硬门禁）
1. **`scripts/release-workflow-signing.test.mjs`**：
   - 解析 `.github/workflows/release.yml`，断言 `refs/tags/v*` 正式发布分支**缺失任一 `ANDROID_*` Secret 时必然 `exit 1`**，不存在正式 tag 静默回退 debug 签名的路径；
   - 断言 `.gitignore` 包含 `client/android/key.properties`、`*.jks`、`*.keystore` 规则，防密钥泄漏入库。

### 4.4 Track D（内置官方源镜像、批量读、状态与芯片修复）
1. **CDN 镜像透明降级与防篡改回归**（100% 离线 mock `Dio`）：
   - 模拟 `raw.githubusercontent.com` 连接超时/复位，`cdn.jsdelivr.net` 返回合法 1,243 漫画 + 33 影视 `index.v2.json` → 断言自动降级成功、逻辑 `repoUrl` 仍规范保留为 `fullCatalogUrl`、共索引可见漫画 844 + 影视 32、**0 次脚本下载**、NSFW 严密隐藏；
   - 安装脚本时若 `raw` 超时自动切 `cdn.jsdelivr.net` 下载；若镜像返回篡改 1 字节的脚本，**SHA-256 校验必须立即拒绝且零落盘**；
   - 第三方非官方仓库 `raw` 失败时，**绝不**改写请求到 `cdn.jsdelivr.net`。
2. **命名绝不误标 + 芯片条零硬裁切（截图 2 精确回归）**：
   - 仅订阅 `videoOnlyUrl` 且其 `repo.name == "Cadence Keiyoushi Converted Repo"` 时，断言展示名为 `Cadence 官方影视仓（纯视频）`、芯片短名为 `官方影视仓`，界面绝不出现误导性的 `Keiyoushi`；
   - 390dp 窄屏下渲染 `ExtensionsTabView` 筛选芯片条，断言芯片文本设 `maxLines: 1, overflow: TextOverflow.ellipsis`、总宽受 `maxWidth: 180` 约束且与右侧计数保持间距无溢出。
3. **失败可见 + 同会话一键重试 + 一键恢复 + 批量读性能**：
   - 模拟 `raw` 与 `cdn` 同时离线 → `defaultRepoSeedState.isFailed == true`、`ExtensionsTabView` 与 `ExtensionReposPanel` 显示重试横幅；切回在线点击「立即重试」立刻成功加载全量 1,243 漫画 + 33 影视；
   - 模拟用户手动删光官方仓后冷启不回弹；在仓库管理页点击「一键恢复官方扩展仓」可随时重新加回；
   - 1,276 条插件订阅/冷启时断言 `SharedPreferencesAsync.getString` 仅读取实际存在开关记录的键（全新用户读取次数为 **0**，彻底消灭 1,276 次串行读取）。

---

## 五、Wave 2 独立只读 `REVIEW.md` 对抗性审阅清单

1. **安全红线 — 镜像回退作用域**：确认 `transportCandidatesFor` 严格限定为官方 `https://raw.githubusercontent.com/niancapy/cadence-extensions/main/`，绝不放行路径穿越（`..`）、片段或非官方仓库域名；确认镜像下载的脚本依然经过完整 SHA-256 校验与 NSFW 写盘前双重原子复核。
2. **安全红线 — 原生外链通道**：确认 `ExternalUrlLauncher` 与 Android/Windows 原生端双端校验仅允许 `https://`，拒绝 `file://`、`intent://`、`javascript:`、`cmd:` 等协议注入。
3. **安全红线 — Android 签名密钥隔离**：确认全仓 `git status` / `git diff` 零 `.jks` / `.keystore` / `key.properties` / base64 私钥残留，且正式 tag 发版缺 Secret 必红灯中止。
4. **体验与视觉 — 双截图回归核验**：确认 4 处分组表单 0 裁切 0 穿线、芯片条 0 硬裁切、设置页显示真实版本号（与 `pubspec.yaml` 一致）、老用户从仅含 `video-index.v2.json` 升级后自动补齐 `index.v2.json` 找回全部 1,243 漫画源。

---

## 六、已排除的死路 / 关键架构权衡

1. **不引入 `url_launcher` / `package_info_plus`**：引入外部原生插件会修改 `pubspec.lock` 并增大 Android/Windows Gradle/CMake 风险；Cadence 仅需打开官方 HTTPS Release 链接与展示当前应用版本号，采用 `AppConfig.appVersion`（配 `pubspec.yaml` 自动单测锁死）+ 35 行原生 `cadence/external_url` 通道更轻、更可控且零外部依赖。
2. **不把 `cdn.jsdelivr.net` 直接当作持久化的 `repoUrl` 主键**：保持逻辑 `repoUrl` 为规范的 `raw.githubusercontent.com` 地址、仅在传输层透明回退 `cdn.jsdelivr.net`，既避免老用户订阅键分裂与存储迁移复杂度，又保留未来无缝切换/增补镜像的弹性。
3. **不在应用内静默自动安装或执行任意扩展脚本**：即使优化「内置源」体验，依然严守 Spec v2 按需懒安装与零自动执行外部 JS 的安全不变量——开箱即可秒见全部官方漫画与影视目录并一键安装，兼顾 Mihon 直觉与安全底线。
4. **不把真实 Release Keystore 提交进 Git 仓库**：始终通过 GitHub Actions Secrets 注入 CI，本地仅支持被 `.gitignore` 忽略的 `key.properties`。

## 下一步与验证命令

- **下一步**：
  1. 协调器向主人汇报四项实查根因（特别是 Android 随机 debug 签名指纹对比与截图 2 漫画源消失的精确原因），并请主人确认/安全配置 4 个 `ANDROID_*` GitHub Actions Secrets；
  2. 协调器并发派发 **Wave 1 Track A / Track B / Track C / Track D**（四轨 100% 零文件重叠）→ 合流执行 **Wave 2** 极薄接线、全量 `make verify` 与独立 [REVIEW.md](../../REVIEW.md) 终审 → 升版并发布首个持久化正式签名版。
- **本规划分支门禁验证**：
  ```powershell
  node scripts/rule-index.mjs check
  git diff --check
  git status -sb
  ```
