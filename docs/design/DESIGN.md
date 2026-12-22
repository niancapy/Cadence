# Cadence 视觉识别与 Flutter Material 3 设计系统规范

> **版本**：v3.0（简洁高级 · 克制中性 Material 3 + 明暗双主题 + 渐进披露）\
> **适用端**：Android / iOS / Windows / macOS（Flutter 单代码库跨端自适应）\
> **关联文档**：[界面设计与交互](../architecture/subsystems/ui-design.md) · [开源参考与选型](../architecture/oss-references.md)

---

## 1. 设计原则：简洁、克制、渐进披露

Cadence 在原生 Flutter Material 3（`useMaterial3: true`）之上建立了一套低饱和度、高留白、强秩序感的影音产品视觉体系：

- **减法优先，消除主画布噪音**：主画布绝不堆放成排输入框、服务器配置表单或冗长说明文字。所有创建、邀请码输入、仓库订阅和服务器配置统一收纳至居中 Material 3 `Dialog`（宽屏）或圆角 `ModalBottomSheet`（窄屏）。
- **克制中性色阶，拒绝廉价高饱和与脏灰**：以低饱和深靛灰（`#3A4F7A`）为 `ColorScheme.fromSeed` 基准，微调明暗两套纯净中性层级：
  - **明亮模式**：温润浅灰白画布 `#F8F9FB`（`surface`），纯白 `#FFFFFF` 浮层卡片（`surfaceContainerLow` / `surfaceContainerLowest`），极细 1px 描边 `#E4E8F0`（`outlineVariant`），深墨正文 `#141820`（`onSurface`）。
  - **暗黑模式**：深邃炭黑画布 `#0F1115`（`surface`），细腻递增容器 `#171A21`（`surfaceContainerLow`）与 `#1E222B`（`surfaceContainer`）及浮层 `#252A35`（`surfaceContainerHigh`），精致暗细边 `#262B36`（`outlineVariant`），柔和亮白正文 `#F0F2F6`（`onSurface`）。
- **三模式低饱和语义角色**：
  - 独看观影：`colorScheme.primary` / `primaryContainer`（沉静靛蓝）
  - 私密双人空间：`colorScheme.tertiary` / `tertiaryContainer`（克制灰玫瑰）
  - 好友放映厅：`colorScheme.secondary` / `secondaryContainer`（清雅雾青）
- **自然中文表达**：界面严禁向用户暴露协议或开发者常量（如 `HOST_ONLY`、`CO_CONTROL`、`DUO_PRIVATE`、`PARTY_ROOM`、`Timekeeper`、`Hot-Promote` 等），全部以简洁克制的自然中文呈现。

---

## 2. 色彩、圆角、间距与动效 Token

### 2.1 明暗主题切换与持久化
- 支持 `ThemeMode.system`（跟随系统，默认）、`ThemeMode.light`（明亮）、`ThemeMode.dark`（暗黑），由 `CadenceThemeController` 持久化至 `SharedPreferences`（`cadence_theme_mode_v1`）。
- 各主视图右上角均提供极简主题切换图标按钮（`home_theme_toggle_btn`），设置页内置原生 `SegmentedButton<ThemeMode>` 单步直达。

### 2.2 统一尺度与动效体系
- **圆角体系**：小控件与输入框 `10px`（`radiusSm` / `radiusControl`）、卡片 `16px`（`radiusCard`）、弹窗与抽屉 `20px`（`radiusSheet`）、胶囊 `999px`（`radiusPill`）。
- **间距网格**：严格遵循 `8 / 12 / 16 / 24 / 32px` 步进；宽屏主内容区居中最大宽 `1080px`，左右留白 `36px`。
- **动效节奏**：模式主题过渡、HUD 淡入淡出与桌面端卡片悬停（`CadenceHoverSurface` 微弱高亮描边 + `1.012×` 轻浮起）统一使用 `220ms`、`Curves.easeOutCubic`。

### 2.3 排版阶梯与等宽数字
- 单一原生系统无衬线字体栈（`Segoe UI Variable` / `SF Pro Text` / `PingFang SC` / `Microsoft YaHei UI` / `Roboto`）。
- 清晰区隔页面标题（`22–26px w600`）、区段标题（`16px w600`）、卡片标题（`14.5px w600`）、正文（`14px w400`）与辅助说明（`12.5px`）。
- 所有时间戳、时长、6 位邀请码（`482 910` 3+3 分组）、在线人数、倍速统一强制 `FontFeature.tabularFigures()`（`CadenceTypography.tabular`）。

---

## 3. 四大一级视图信息架构

| 一级视图 | 核心职责与极简排布 |
| :--- | :--- |
| **观影**（默认首页） | 顶部极简标题 + 胶囊搜索栏 + 主题切换；仅在存在本地观看记录时展示「继续观看」（16:9 卡片、底边 3px 细进度条、等宽时间），无历史时完全隐藏；下方为 16:9「精选片库」网格（每卡仅 1 行片名 + 1 行集数/线路数，无标签堆砌）。 |
| **同看** | 宽屏等宽并排、窄屏上下排布的两张充裕留白大卡：「私密双人空间」与「好友放映厅」，每卡仅含图标、标题、一句短描述（≤16 字）及底部 2 个克制操作按钮；有历史双人记录时显示单条「继续上次观看」快捷条；所有建房与输入邀请码均通过居中弹窗/底部抽屉渐进披露。服务器状态收敛为右上角极细胶囊，点击弹窗配置。 |
| **片源** | 右上角单个「添加订阅」按钮弹出简洁 HTTPS 订阅弹窗；下方分组清单展示已启用片源与订阅仓库，集成简洁片源检索与选集直达。 |
| **设置** | 原生系统设置风格分组清单（外观主题分段切换、默认昵称、同步服务器地址、关于 Cadence）。 |

---

## 4. 影院级极简 `WatchPage` 与跨端断点

| 断点宽度 (`dp`) | 导航骨架 | 主画布排布 | 播放页抽屉 |
| :--- | :--- | :--- | :--- |
| `< 900`（移动与窄窗） | 底部清爽 `NavigationBar` | 单列流 + 响应式 1–2 列片库网格 | 底部 `20px` 圆角面板（高 `62%`） |
| `>= 900`（桌面宽屏） | 左侧极简 `NavigationRail`（宽 `84px`） | 居中 `1080px` 画布、36px 页边距、3 列片库与并排双空间大卡 | 右侧 `360px` 侧边抽屉 |

- **纯粹黑底与红线 1**：`WatchPage` 画布在明暗双主题下均保持纯黑 `#000000`，底层 `Video` 子树在 `initState` 一次性创建并经 `AnimatedBuilder.child` 常驻挂载，模式切换、主题切换、抽屉开关与手势交互全程不重建。
- **智能隐藏 HUD**：播放中无操作 3 秒平滑淡出，鼠标移动或轻触画面平滑唤出；顶部仅保留返回、单行片名/集数、同看模式微胶囊及右侧极简图标按钮；底部为悬停微增高的纤细进度条（`3px → 4.8px`）、左侧播放/快进快退/等宽时间戳及右侧倍速胶囊/静音/沉浸全屏。
- **极简空房引导**：居中单卡（1 柔和图标 + 1 句短标题 + 1 主按钮「选择影片」）。
- **输入覆盖**：完整保留桌面端快捷键（`Space` / 方向键 / `[` `]` / `F` / `M` / `P` / `R` / `U` / `E` / `Esc`，含输入框聚焦保护）与移动端触控手势。
