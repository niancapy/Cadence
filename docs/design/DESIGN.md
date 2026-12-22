# Cadence 视觉识别与 Flutter Material 3 设计系统规范

> **版本**：v2.0（Flutter 经典默认 Material 3 + 明暗主题双模式）\
> **适用端**：Android / iOS / Windows / macOS（Flutter 单代码库跨端自适应）\
> **关联文档**：[界面设计与交互](../architecture/subsystems/ui-design.md) · [开源参考与选型](../architecture/oss-references.md)

---

## 1. 视觉方向：原生经典 Flutter Material 3 + 明暗一键切换

Cadence 回归清爽、克制、耐看的 **Flutter 经典默认 Material 3** 风格（参考 `Predidit/Kazumi`、`miru-project/miru-app` 等开源 Flutter 影音项目的原生质感），取消厚重暗黑影院定制皮肤、重渐变背景与过多自定义边框：

- **标准 `ColorScheme.fromSeed` 色彩生成**：以经典 `Colors.indigo` 为种子色，分别生成完整的 **明亮（Light）** 与 **暗黑（Dark）** 两套原生 Material 3 `ThemeData(useMaterial3: true)`。
- **支持三种主题模式**：`ThemeMode.system`（跟随系统，默认）、`ThemeMode.light`（明亮）、`ThemeMode.dark`（暗黑），由 `CadenceThemeController` 持久化至 `SharedPreferences`（`cadence_theme_mode_v1`）。
- **一键即时切换**：
  - `HomeHubPage` 顶部原生 `AppBar` 右上角提供明暗主题切换图标按钮（`home_theme_toggle_btn`），点击按 `跟随系统 → 暗黑 → 明亮 → 跟随系统` 循环平滑切换；
  - 设置页提供原生 `SegmentedButton<ThemeMode>`（`跟随系统` / `明亮` / `暗黑`）直接单步直达。
- **三模式克制语义区分**：Solo / Private Duo / Party Room 不再强行改变全局底色，而是直接派生自当前 `ColorScheme` 的标准语义色阶：
  - **Solo 独看**：`colorScheme.primary` / `primaryContainer`
  - **Private Duo 私密双人**：`colorScheme.tertiary` / `tertiaryContainer`（搭配 `2/2 永久锁房` 徽标）
  - **Party Room 好友多人**：`colorScheme.secondary` / `secondaryContainer`

---

## 2. 色彩与对比度规则（明暗双主题一致可读）

### 2.1 应用层组件（HomeHub / 插件中心 / 设置 / 抽屉 / 弹窗）

所有常规界面组件严格使用原生 Material 3 `ColorScheme` 语义对，确保在明亮与暗黑模式下均具备高对比度、无发白或看不清问题：

| 语义层级 | Material 3 Role | 典型用途 |
| :--- | :--- | :--- |
| 页面画布 | `surface` | `Scaffold`、`NavigationRail`、`NavigationBar` |
| 卡片与列表容器 | `surfaceContainerLow` / `Card.outlined` / `Card.filled` | 主续播卡、最近观看、片库卡片、双人/多人空间卡 |
| 输入框与搜索栏 | `surfaceContainerLowest` / `surfaceContainerHigh` | 顶部圆角搜索栏、房间码输入、仓库订阅输入 |
| 悬浮卡片 / 抽屉 / 弹窗 | `surfaceContainerHigh` / `Dialog` / `ModalBottomSheet` | 选集与线路抽屉、拉人同看抽屉、空房选片引导卡、错误重试卡、成员列表弹窗 |
| 主/次文字 | `onSurface` / `onSurfaceVariant` | 标题、正文、副标题、剧集信息 |
| 边框分割 | `outlineVariant` / `outline` | `Card.outlined` 描边、`Divider`、`VerticalDivider` |
| 错误与成功提示 | `errorContainer` / `onErrorContainer`、`primaryContainer` / `onPrimaryContainer` | 仓库校验报错、锁房提示、订阅成功反馈 |

### 2.2 视频放映画布与悬浮 HUD（WatchPage）

- **纯黑放映画布**：`WatchPage` 视频背景层（Z0）在明亮与暗黑主题下始终保持纯黑 `#000000`（`surfaceCinema`）。
- **视频上方的透明控制层（Z1–Z5）**：上下保护暗幕（`scrimTop` / `scrimBottom`）+ 半透明黑胶囊（`overlayHud`）+ 清晰白色原生 Material 图标、文字与标准白色 `Slider`，保证无论应用处于明亮还是暗黑主题，浮在视频上的控制栏始终高对比清晰可见。
- **视频上的卡片/抽屉/弹窗（Z6）**：`WatchEmptyMediaGuide`、`EpisodeSelectorPanel`、`HotPromotePanel`、`PluginAlignLoadingOverlay`、`MediaResolveErrorOverlay`、`PartyMembersDialog` 均采用原生 Material 3 `Card` / `Material` / `AlertDialog`，自动跟随当前明亮或暗黑主题切换。

---

## 3. 排版、等宽数字与组件体系

- **字体栈**：跨端原生系统无衬线字体（Windows `Segoe UI Variable` / `Microsoft YaHei UI`，macOS/iOS `SF Pro Text` / `PingFang SC`，Android `Roboto` / `Noto Sans CJK SC`）。
- **强制等宽数字（`FontFeature.tabularFigures()`）**：通过 `CadenceTypography.tabular(...)` 应用于播放时间戳、进度时长、6 位邀请码（`482 910` 3+3 分组）、倒计时、倍速及设备标识。
- **原生 Material 3 控件优先**：
  - 导航：`AppBar` + 宽屏/中屏 `NavigationRail`（`>=1120dp` 自动 `extended: true`）+ 移动端 `NavigationBar`；
  - 按钮与选择：`FilledButton`、`FilledButton.tonal`、`OutlinedButton`、`TextButton`、`SegmentedButton`、`ChoiceChip`、`ActionChip`；
  - 卡片与列表：`Card.outlined`、`Card.filled`、`ListTile`、`LinearProgressIndicator`。

---

## 4. 跨端响应式布局与输入规范

| 断点宽度 (`dp`) | 导航骨架 | HomeHub 内容排布 | WatchPage 抽屉 |
| :--- | :--- | :--- | :--- |
| `< 600`（Compact 手机） | 底部 `NavigationBar` | 单列流 + 横向滚动演示片库卡片 | 底部圆角面板（高 `62%`） |
| `600 – 879`（Medium 窄窗/小平板） | 左侧紧凑 `NavigationRail` | 单列流居中（最大宽 `1120dp`） | 右侧 `360dp` 侧面板（`>=720dp`） |
| `880 – 1119`（Expanded 桌面） | 左侧紧凑 `NavigationRail` | 左 62% 独看/片库 + 右 38% 双人/多人空间 | 右侧 `360dp` 侧面板 |
| `>= 1120`（Wide 桌面） | 左侧展开 `NavigationRail(extended: true)` | 居中 `1120dp` 双栏 + 3 列片库卡片 | 右侧 `360dp` 侧面板 |

- **红线 1 保持**：`WatchPage` 在 `initState` 中一次性创建视频视图并通过 `AnimatedBuilder.child` 常驻挂载，模式热切换（Solo ↔ Duo ↔ Party）及明暗主题切换均不重建底层 `Video` 子树。
- **桌面快捷键**：`Space`、`←`/`→`（含 `Shift` ±30s）、`↑`/`↓`、`[`/`]`、`F`、`M`、`P`、`R`、`U`、`E`、`Esc`，文本输入框聚焦时自动屏蔽播放热键。
- **移动端手势**：单点显隐 HUD、左/中/右双击（-10s / 播放暂停 / +10s）、横向拖动精确预览进度。
