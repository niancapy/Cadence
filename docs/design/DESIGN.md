# Cadence 视觉识别与 Apple HIG 跨端设计系统规范

> **版本**：v4.0（Apple HIG：Clarity · Deference · Depth · 明暗 OLED 分层 · 桌面无边框一体化标题栏）\
> **适用端**：Android / iOS / Windows / macOS（Flutter 单代码库零额外依赖跨端自适应）\
> **关联文档**：[界面设计与交互](../architecture/subsystems/ui-design.md) · [开源参考与选型](../architecture/oss-references.md)

---

## 1. 设计原则：Clarity · Deference · Depth

Cadence 在原生 Flutter 之上以零新增第三方依赖落地苹果人机界面指南（Apple HIG）视觉与交互体系：

- **Clarity（清晰秩序）**：精准 Apple 排版阶梯、自然中文母语标签（彻底隔离协议/内部常量）、单一克制强调色与 `0.5px` 精细发丝分隔线，降低信息扫描成本。
- **Deference（内容优先）**：退让界面装饰，将首屏 80%+ 面积交还给影视与漫画封面墙及播放/阅读画布；主画布零堆叠表单，创建房间、输入邀请码、添加仓库与中转服配置统一收敛为居中对话框（宽屏）或安全底部弹层（窄屏）。
- **Depth（克制层次）**：通过分组画布与浮起卡片的明度阶梯、半透明毛玻璃导航栏/HUD（`BackdropFilter`）与微悬停抬升建立空间关系，而非厚重阴影或粗硬边框。

---

## 2. Apple HIG 色彩、排版、圆角与动效 Token

唯一真源位于 [cadence_theme.dart](../../client/lib/theme/cadence_theme.dart)。

### 2.1 明暗与 OLED 分层色阶
- **明亮模式（Light）**：分组画布 `#F2F2F7`（`surface`），Inset 卡片 `#FFFFFF`（`surfaceContainerLow`），控件与搜索框底 `#E5E5EA`（`surfaceContainer`），悬停与微标底 `#D1D1D6`（`surfaceContainerHigh`），毛玻璃面板基色 `#F9F9FB`（82% 透明 + `blur 20`），`0.5px` 发丝线 `#C6C6C8`（`outlineVariant`），主字 `#000000`，辅字 `#6C6C70`。
- **暗黑模式（OLED Dark）**：OLED 纯黑画布 `#000000`（`surface`），递增容器 `#1C1C1E`（`surfaceContainerLow`）→ `#2C2C2E`（`surfaceContainer`）→ `#3A3A3C`（`surfaceContainerHigh`），毛玻璃面板基色 `#161618`（84% 透明 + `blur 20`），`0.5px` 发丝线 `#38383A`（`outlineVariant`），主字 `#FFFFFF`，辅字 `#98989D`。
- **克制语义与三模式色板**：
  - 主强调色 / 独看：Apple System Blue `#007AFF`（Light）/ `#0A84FF`（Dark）
  - 情侣房专属：Apple Pink/Rose `#FF2D55`（Light）/ `#FF375F`（Dark）
  - 多人房专属：Apple Indigo `#5856D6`（Light）/ `#5E5CE6`（Dark）
  - 危险操作与受控 `18+` 徽标：iOS System Red `#FF3B30`（Light）/ `#FF453A`（Dark）
  - 成功 / 警告状态：`#34C759` / `#30D158` 与 `#FF9500` / `#FF9F0A`

### 2.2 主题持久化、排版与尺度
- **主题控制**：支持 `跟随系统`（默认）/ `明亮` / `暗黑`，由 `CadenceThemeController` 持久化至 `cadence_theme_mode_v1`。桌面端在左侧栏底部提供全局唯一切换按钮（`home_theme_toggle_btn`）；设置页「外观与显示」内置滑块分段单步直达。
- **排版阶梯**：系统无衬线字体栈（`SF Pro Display` / `SF Pro Text` / `PingFang SC` / `Segoe UI Variable` / `Microsoft YaHei UI` / `Roboto` / `Noto Sans CJK SC`）；大标题 `28pt w700`（紧凑横屏收敛至 `22pt`）、弹窗/组标题 `17pt w600`、正文 `15.5pt`、辅助 `13pt`；所有时长、页码、数量、倍速与 `3+3` 邀请码强制 `FontFeature.tabularFigures()`（`CadenceTypography.tabular`）。
- **圆角与动效**：控件/搜索框 `10dp`、海报卡 `12dp`、Inset 分组卡 `14–16dp`、弹层/对话框 `20dp`、胶囊 `999dp`；分隔线统一 `0.5px`；模式与悬停过渡统一 `220ms`、`Curves.easeOutCubic`。

---

## 3. 共享 Apple HIG 原语与桌面无边框标题栏（零新增依赖）

### 3.1 9 个共享 UI 原语
[apple_hig_widgets.dart](../../client/lib/theme/apple_hig_widgets.dart) 仅复用 Flutter SDK 自带的 `CupertinoSlidingSegmentedControl`、`CupertinoSwitch` 与 `BackdropFilter`（严禁引用 `CupertinoIcons`，全仓图标使用 Material `Icons.*_rounded` / `*_outlined`），为全应用提供统一原语：
1. `AppleHairlineDivider`：`0.5px` 横/纵发丝分隔线；
2. `AppleGroupedSection`：iOS Settings 风格 Inset Grouped 分组容器（含组头、脚注与自动缩进发丝线）；
3. `AppleGroupedRow`：带可选 `28×28` 圆角彩色图标底座、尾值与尖括号的分组行；
4. `AppleSlidingSegmentedControl`：明暗适配滑动分段控件；
5. `AppleSearchField`：Spotlight 风格圆角搜索框（含清空与可选取消键）；
6. `AppleFrostedBar`：`ClipRect` + `BackdropFilter(sigma: 20)` + `0.5px` 边线毛玻璃栏；
7. `AppleSheetHeader`：统一居中抓手、标题、关闭钮与发丝底线弹层头；
8. `AppleEmptyState`：内容优先极简空态（无笨重外框卡片，内置小视口保护）；
9. `AppleGroupedSliverTile`：供 `SliverList.builder` 1,243+ 条虚拟化列表复用的 Inset Grouped 首尾圆角与发丝线封装。

### 3.2 桌面端无边框 Apple HIG 标题栏
[desktop_window_chrome_controller.dart](../../client/lib/core/platform/desktop_window_chrome_controller.dart) 与 [desktop_window_frame.dart](../../client/lib/theme/desktop_window_frame.dart) 经原生 `MethodChannel('cadence/window_chrome')` 对接 [win32_window.cpp](../../client/windows/runner/win32_window.cpp)、[flutter_window.cpp](../../client/windows/runner/flutter_window.cpp) 与 [MainFlutterWindow.swift](../../client/macos/Runner/MainFlutterWindow.swift)（并预留 Linux 契约）：
- **Windows / macOS**：去除系统原生白条，呈现 `38dp` 明暗一体化标题栏（背景无缝衔接 `surfacePanel` + 底部 `0.5px` 发丝线），支持拖拽移动、双击最大化/还原、三枚 `44×38dp` 窗控（最小化、动态最大化/还原、悬停 Apple System Red 的关闭按钮）、Windows 11 原生圆角阴影与 `6dp` 四边四角缩放、最大化工作区夹紧（不遮任务栏、不裁边缘），点击关闭或 `Alt+F4` 均先干净停播音频再退出（`600ms` 超时兜底）。
- **全屏互斥与零重建**：在 [main.dart](../../client/lib/main.dart) 的 `MaterialApp.builder` 层包裹 `DesktopWindowFrame`，并与 [player_fullscreen_adapter.dart](../../client/lib/core/player/player_fullscreen_adapter.dart) 及原生 `WM_STYLECHANGED` / `NSWindow` 全屏回调同步，进入全屏仅收起 `38dp` 标题栏而保持 `Navigator` 与底层 `Video` 子树零重建；退出全屏立即刷新非客户区帧（`SWP_FRAMECHANGED`），杜绝系统标题栏复活。
- **移动端零侵入**：Android / iOS 直接返回 `child`，零渲染、零占位、零通道调用。

---

## 4. 四大一级视图与六分组设置信息架构

| 一级视图 | Apple HIG 核心排布与交互 |
| :--- | :--- |
| **发现**（默认首页） | Apple Large Title「发现」+ `AppleSearchField` 内联展开搜索 + 排序/显示选项 + `AppleSlidingSegmentedControl`（`全部 / 影视 / 漫画 / 收藏`）；横滑「继续看 / 继续读」条与 `2:3` 海报网格；无内置测试源时展示清爽 `AppleEmptyState` 引导前往扩展探索。 |
| **房间** | 大标题「房间」+ 创建/加入房间渐进披露弹窗 + `0.5px` 发丝边服务状态胶囊 + `AppleSlidingSegmentedControl`（`全部 / 情侣房 / 多人房`）与 Inset 风格房间卡。 |
| **扩展** | 纯 HTTPS 仓库订阅（彻底移除「导入本地扩展」与「导入小果影视源」UI 入口）；顶栏最右端固定 Apple Blue `+ 添加仓库` 主操作位（移动端严格 2 行零悬垂第三行，仓库图标采用 `Icons.bookmarks_outlined`）；统一跨媒体分段标签 **`内容源` \| `扩展库`**；顶栏零「显示 18+」开关露出；桌面宽屏提供 `0.5px` 纵向分隔的无阻塞 Master-Detail。 |
| **设置** | 真 iOS Settings Inset Grouped / macOS System Settings 双栏 **6 大分组**：① 外观与显示、② 视频播放设置、③ 漫画阅读设置、④ 房间与连接、⑤ **扩展与内容安全**（唯一承载会话级 `显示 18+ 成人扩展（NSFW）` 开关，顶层副标题零 `18+` 露出、冷启默认关闭不持久化、关后瞬间撤权停播）、⑥ 关于与数据。 |

---

## 5. 沉浸音画毛玻璃 HUD 与跨端断点

| 断点视口 (`dp`) | 导航骨架 | 主画布与详情 | 播放/阅读抽屉 |
| :--- | :--- | :--- | :--- |
| `< 900` 竖屏（如 `390×844` / `320×700`） | 底部 `AppleFrostedBar` + 无厚胶囊指示器 `NavigationBar` + `SafeArea(maintainBottomViewPadding: true)` 避让 48dp 三键栏 | 单列流 + 自适应 2–4 列 `2:3` 海报网格 + 移动单列详情与 FAB | 底部 `20dp` 圆角安全抽屉（含横屏软键盘扣高让位） |
| `>= 600` 且高 `< 500`（如 `844×390`） | 左侧 `72dp` 毛玻璃 `NavigationRail` | 紧凑大标题 + 4–5 列网格 | 底部自适应安全抽屉 |
| `>= 900` 桌面/平板横屏（如 `1280×800`） | 左侧可收展 `AppleFrostedBar` + `NavigationRail`（`204dp` / `84dp`），底部固定唯一主题开关 | 最大 `1320dp` 画布 + 桌面双栏详情与 Master-Detail 扩展栏 | 右侧 `340–380dp` Apple Inspector 毛玻璃抽屉 |

- **绝对红线 1 与毛玻璃浮层**：`WatchPage` 与 `ComicReaderPage` 底层 `media_kit` `Video` 与阅读画布全程零重建；顶/底控条、倍速/缓冲胶囊、共读领读与页码标签均采用半透明 `BackdropFilter` 毛玻璃材质与 `0.5px` 微描边；全端所有主页面、弹层与标题栏均内置 `< 260×120` 预热期保护，确保 Android `0×0` / `10×10` 冷启预热帧零溢出恢复。
