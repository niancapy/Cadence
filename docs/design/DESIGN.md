# Cadence 视觉识别与 Flutter 设计系统规范

> **版本**：v1.0（Wave 1 设计基准）  
> **适用端**：Android / iOS / Windows / macOS（Flutter 单代码库跨端自适应）  
> **关联文档**：[核心页面与三模式交互规范](./flows-and-wireframes.md) · [单文件交互原型](./preview.html)

---

## 1. 品牌美学方向：暗黑影院优先（Dark-First Cinema）

Cadence 的核心体验是「**一套本地优先（Local-First）放映底座，随关系自然流转的三种观看节拍**」。界面的首要职责是让画面成为绝对主角——chrome 退居暗室深处，信息只在需要被感知的那一刻浮现，并在 3 秒后安静隐退。

### 1.1 视觉基调与反模式红线

- **基底材质（Warm Obsidian Cinema）**：摒弃刺眼的纯黑大色块拼接与泛滥的赛博紫蓝渐变，采用低眩光暖曜石深灰阶（`#0B0C0F` → `#121419` → `#191C23`）承载应用层，仅将纯黑（`#000000`）保留给视频放映画布与黑边（Letterbox），以在 OLED 移动端与桌面暗室环境下获得最高对比度与最低视觉疲劳。
- **景深层次**：通过极细 1px 描边（Hairline Border，`rgba(255,255,255,0.08)`）和明度微阶区分层级，而非廉价的彩色发光阴影（Glow Halo）或无节制的大面积高饱和磨砂玻璃。播放器上的悬浮胶囊仅在保证可读性的前提下使用克制的半透明暗幕（`rgba(11,12,15,0.72)` + `12px` 轻模糊）。
- **严格拒绝的反模式（Anti-Patterns）**：
  1. 拒绝紫蓝/粉紫霓虹 AI 渐变背景与渐变文字；
  2. 拒绝「同尺寸图标+标题+简介」的均等网格模板页与嵌套卡片（Nested Cards）；
  3. 拒绝在正式 UI 控件中使用 Emoji 充当图标（统一采用 1.5px 细圆角线性图标族，如 Material Symbols Rounded / Lucide 风格自定义 SVG）；
  4. 拒绝用侧边彩色竖条装饰卡片（改用整体微描边、顶部微状态或前导图标）；
  5. 拒绝为了「看起来像技术产品」而滥用等宽字体——等宽仅用于时间戳、同步误差、邀请码与倒计时数值。

### 1.2 三模式差异化情绪气质

三模式共享同一套深色影院基底与空间布局骨架，**仅通过克制的微强调色（Micro-Accent）、HUD 信息密度与交互语态**切换情绪，确保单人热升级为双人/多人或退回独看时视觉零跳变、不断流：

| 维度 | Solo（纯净独看态） | Private Duo（私密双人态） | Party Room（好友派对态） |
| :--- | :--- | :--- | :--- |
| **情绪关键词** | 静谧、克制、零社交噪音、工具精度 | 温暖、专属、安全感、暗室微灯 | 清爽、有序、协作感、低干扰同步 |
| **主微强调色** | **Silver Mist 银雾白** `#E6E4DF` + 辅助工具灰绿 `#8FA89B` | **Warm Ember 暖陶珊瑚** `#E08A7B`（暗底微暖 `#2A1B19`） | **Signal Jade 信号青** `#4CC9B0`（控场/暂离警示琥珀 `#F0B44C`） |
| **视觉锚点** | 右上角单枚低存在感「拉人同看」胶囊，随控制栏自动隐去 | 顶部伴侣状态胶囊 + 永久锁房印记 `2/2 永久锁房` + 暖色 POKE 涟漪 | 顶部有序成员头像簇 + 控场/锁房状态条 + 智能缓冲点名屏障 HUD |
| **默认信息密度** | 极低（仅标题、播放控制与时间轴） | 低（仅 1 位伴侣状态 + 最多 3 条双人悄悄话气泡） | 中（头像簇折叠上限 5 枚 + 屏障状态条 + 右上安全区轻弹幕） |
| **主题色过渡** | 基准态 | 通过 `ThemeExtension.lerp` 在 `320ms` 内将强调色平滑插值切换 | 同上，视频层 `Video` Widget 保持挂载不重建 |

---

## 2. Design Tokens 完整规范

### 2.1 色彩体系（Color Tokens）

所有文本与交互前景均按 WCAG 2.1 AA 基准校核：正文与输入框占位符在对应表面上的对比度 ≥ `4.5:1`，大字号与图形控件边框/图标 ≥ `3.0:1`。

#### A. 基础表面与遮罩（Surface / Card / Overlay）

| Token 名称 | Hex / RGBA | 用途说明 | 典型场景 |
| :--- | :--- | :--- | :--- |
| `surfaceCinema` | `#000000` | 绝对纯黑视频放映层 | `WatchPage` 视频画布与黑边 |
| `surfaceCanvas` | `#0B0C0F` | 应用最底层画布 | `HomeHub` 页面底色、桌面窗口背景 |
| `surfacePanel` | `#121419` | 次级结构容器 / 侧边栏 | 桌面端左侧导航栏、设置面板基底 |
| `surfaceCard` | `#181B22` | 内容卡片与主区块 | 最近观看续播卡、双人空间卡、派对房卡 |
| `surfaceElevated` | `#20242E` | 悬浮态 / 弹出层 / 抽屉 | 热升级抽屉、成员列表 Popover、右键菜单 |
| `surfaceInput` | `#14171D` | 输入框内槽底色 | 搜片栏、6 位房间码输入框、气泡输入条 |
| `overlayHud` | `rgba(11, 12, 15, 0.74)` | 视频上方 HUD 胶囊基底 | 顶部模式胶囊、气泡气泡底、屏障点名条 |
| `overlayHudStrong` | `rgba(11, 12, 15, 0.88)` | 视频上方模态/抽屉底 | 热升级浮层、缺失插件对齐浮层 |
| `scrimTop` | `linear(180deg, rgba(0,0,0,0.72) 0%, rgba(0,0,0,0) 100%)` | 顶部渐变暗幕 | 保证顶部 HUD 在亮画面上的文字可读性 |
| `scrimBottom` | `linear(0deg, rgba(0,0,0,0.82) 0%, rgba(0,0,0,0) 100%)` | 底部渐变暗幕 | 保证进度条、时间戳、输入栏高对比度 |
| `borderSubtle` | `rgba(255, 255, 255, 0.07)` | 默认 1px 细分割线 | 卡片外框、侧边栏分割线 |
| `borderDefault` | `rgba(255, 255, 255, 0.13)` | 悬浮态/输入框默认框 | 按钮描边、输入框默认态 |
| `borderFocus` | `rgba(255, 255, 255, 0.34)` | 键盘焦点环 / 激活框 | 桌面键盘导航 Focus Ring |

#### B. 排版与语义色（Typography & Semantic）

| Token 名称 | Hex / RGBA | 对比度（对 `#181B22`） | 用途说明 |
| :--- | :--- | :--- | :--- |
| `textPrimary` | `#F2F1EE` | `15.4:1` | 主标题、核心正文、播放时间戳（暖白防刺眼） |
| `textSecondary` | `#A4A8B3` | `7.1:1` | 副标题、剧集信息、图标默认态 |
| `textMuted` | `#747A88` | `4.52:1` | 占位符、次级时间戳、禁用态辅助文案 |
| `textOnAccent` | `#0B0C0F` | `> 8.0:1` | 高亮实心按钮上的深色文字（保证绝对清晰） |
| `semanticSuccess` | `#52C997` | `8.9:1` | 已同步、已就绪、在线绿点、中转服已连接 |
| `semanticWarning` | `#F0B44C` | `10.1:1` | 本地暂离态、房主锁房标志、WS 重连提示、缓冲等待 |
| `semanticDanger` | `#E86B6B` | `5.8:1` | 错误提示、插件解析失败、踢出/强制断开确认 |
| `semanticInfo` | `#6BA6E8` | `6.7:1` | 追帧微调提示（`1.05x`）、插件拉取进度、系统通知 |

#### C. 三模式微强调色（Mode Micro-Accents）

| 模式 | 主强调 `accent` | 浅高光 `accentSoft` | 暗胶囊底 `accentSurface` | 胶囊边框 `accentBorder` |
| :--- | :--- | :--- | :--- | :--- |
| **Solo 独看** | `#E6E4DF`（银雾白） | `#8FA89B`（松烟灰绿，用于「拉人同看」引导图标） | `rgba(230, 228, 223, 0.10)` | `rgba(230, 228, 223, 0.18)` |
| **Private Duo 双人** | `#E08A7B`（暖陶珊瑚） | `#F4B8A8`（柔光暖杏，POKE 涟漪外圈） | `rgba(224, 138, 123, 0.16)` | `rgba(224, 138, 123, 0.36)` |
| **Party Room 多人** | `#4CC9B0`（信号青） | `#86DFCD`（清透薄荷，屏障就绪进度条） | `rgba(76, 201, 176, 0.15)` | `rgba(76, 201, 176, 0.34)` |

#### D. 多人房成员身份色板（Party Member Palette · 8 色）

用于多人房顶部头像簇底色与轻弹幕署名标识，全部控制在中低饱和度、高明度区间（在深色弹幕底上文字/圆点对比度 ≥ `5.0:1`，头像内首字用 `#0B0C0F` 对比度 ≥ `7.0:1`）：

`#6CC4B2`（青瓷） · `#E39C7E`（暖杏） · `#7FAEE8`（晴蓝） · `#D8B86A`（琥珀砂） · `#B89BE0`（烟紫） · `#8CC98A`（苔绿） · `#E38DA2`（浅绯） · `#8EC5D6`（雾青）

---

### 2.2 排版与等宽数字规则（Typography & Tabular Numerals）

#### A. 跨端中英混排字体栈

采用各端系统原生高质量无衬线字体（零外部字体包体积负担、渲染最锐利），拉丁字符优先，中文自然回落：

- **Flutter `fontFamilyFallback` 策略**：
  - **macOS / iOS**：`SF Pro Text` → `PingFang SC`
  - **Windows**：`Segoe UI Variable` / `Segoe UI` → `Microsoft YaHei UI`
  - **Android**：`Roboto` → `Noto Sans CJK SC` / `HarmonyOS Sans SC`
- **Web / 原型回退栈**：`"Inter", -apple-system, BlinkMacSystemFont, "SF Pro Text", "PingFang SC", "Segoe UI", "Microsoft YaHei UI", "Noto Sans SC", sans-serif`

#### B. 紧凑工具字阶（1.15–1.2 比例，固定像素/dp，非流式缩放）

| 层级 Token | 字号 (sp/px) | 字重 | 行高 (height) | 字距 (letterSpacing) | 典型用途 |
| :--- | :--- | :--- | :--- | :--- | :--- |
| `displayPage` | `24` | `600 SemiBold` | `1.25` | `-0.02em` | HomeHub 问候/主标题、热升级成功 6 位码展示 |
| `titleCard` | `17` | `600 SemiBold` | `1.32` | `-0.01em` | 剧集名、双人空间名、抽屉/弹窗标题 |
| `titleSection` | `14` | `600 SemiBold` | `1.35` | `0.01em` | 模块分组标题（最近观看 / 私密空间 / 派对厅） |
| `bodyPrimary` | `14` | `400 Regular` | `1.50` | `0` | 正文描述、输入框文本、剧集简介 |
| `bodyCompact` | `13` | `500 Medium` | `1.40` | `0` | 播放器顶部 HUD 胶囊文案、轻弹幕正文、按钮标签 |
| `labelCaption` | `12` | `500 Medium` | `1.35` | `0.01em` | 次级标签、集数副标、成员在线状态 |
| `labelMicro` | `11` | `500 Medium` | `1.25` | `0.02em` | 锁房微徽章、同步误差微标、键盘快捷键提示键帽 |
| `codeDisplay` | `28` | `600 SemiBold` | `1.20` | `0.18em` | 6 位配对/房间码大字展示（强制等宽数字） |

#### C. 强制等宽数字规则（`tabular-nums`）

**硬性工程要求**：在所有动态跳动或需要纵向对齐的数字上，Flutter 必须附加 `fontFeatures: [FontFeature.tabularFigures()]`，Web/CSS 必须附加 `font-variant-numeric: tabular-nums`。

- 播放器当前时间与总时长（`01:12:34 / 01:45:00`）
- 本地暂离落后时间（`落后房间 00:42`）
- 智能缓冲屏障人数与超时倒计时（`就绪 3/4 · 07s`）
- 倍速与软追帧微调显示（`1.05x` / `1.25x`）
- 6 位配对码 / 房间码（`482 910`，3+3 视觉分组，避免误读）
- 时钟同步 RTT / 偏移诊断信息（`+18ms`）

---

### 2.3 间距、圆角与层级体系（Spacing, Radius & Elevation）

- **4pt 基准间距网格**：`xs = 4`、`sm = 8`、`md = 12`、`lg = 16`、`xl = 20`、`xxl = 28`、`section = 36`。
  - 规则：关联控件组内间距 ≤ `8dp`，卡片内边距 `16–20dp`，大模块间留白 `24–32dp`，标题上方间距严格大于下方间距（如上 `24dp` / 下 `12dp`）。
- **圆角家族（Radius）**：
  - `radiusSm = 8dp`（输入框、快捷标签、键帽、集数胶囊）
  - `radiusMd = 12dp`（标准按钮、气泡单条、次级列表项）
  - `radiusLg = 16dp`（HomeHub 主卡片、桌面抽屉容器）
  - `radiusSheet = 20dp`（移动端底部 BottomSheet 顶部圆角）
  - `radiusPill = 999dp`（播放器顶部状态胶囊、头像、模式徽章、暂离追平条）
- **WatchPage Z-Index 严格层级表（从底到顶）**：
  1. `Z0`：视频画面层（`media_kit_video` `Video` Widget，全程常驻不销毁）
  2. `Z1`：上下渐变保护暗幕（`scrimTop` / `scrimBottom`，随 HUD 显隐同步淡入淡出）
  3. `Z2`：视频字幕安全区（画面底部 `12%–22%`，所有轻弹幕与浮层禁止侵入此带）
  4. `Z3`：轻弹幕与双人气泡层（右上安全区，距顶 `64dp`、距右 `16dp`，不遮挡字幕且不压住顶部胶囊）
  5. `Z4`：常驻微状态层（即使播放控制栏隐藏，仅在异常/关键同步期可见：`等待就绪屏障条`、`本地暂离追平胶囊`、`WS 重连微标`、`POKE` 瞬间涟漪）
  6. `Z5`：播放 HUD 控制层（顶部导航/模式胶囊 + 底部进度条/播放控制/输入栏，无操作 `3000ms` 自动淡出，输入框聚焦或抽屉打开时锁定常亮）
  7. `Z6`：热升级浮层 / 成员 Popover / 缺失插件拉取对齐遮罩

---

### 2.4 动效曲线与触感反馈规范（Motion & Haptics）

动效只用于传达**状态转换与空间因果**，拒绝装饰性弹跳和入场编排秀：

| 动效类别 | 时长 | 曲线（Flutter / CSS） | 行为说明 |
| :--- | :--- | :--- | :--- |
| **微交互状态**（Hover / Press / Focus） | `140ms` | `Curves.easeOutCubic` / `cubic-bezier(0.22, 1, 0.36, 1)` | 按钮按压缩放 `0.97`、描边提亮 |
| **HUD 显隐切换** | `220ms` 淡入 / `280ms` 淡出 | `Curves.easeOutCubic` | 顶部微位移 `-6dp`、底部微位移 `+6dp` + Opacity |
| **模式热切换（Solo ↔ Duo ↔ Party）** | `320ms` | `Curves.easeOutExpo` / `cubic-bezier(0.16, 1, 0.3, 1)` | `CadenceTokens.lerp` 平滑过渡强调色；新胶囊以 `scale(0.96 -> 1)` + 淡入衔接，**视频层 0ms 无中断** |
| **抽屉 / BottomSheet 进出** | `260ms` 入 / `200ms` 出 | `Curves.easeOutExpo` | 桌面从右侧滑入（宽度 `360dp`），移动从底部弹出 |
| **双人 POKE 涟漪** | `750ms` | `Curves.easeOutQuart` | 伴侣胶囊及画面边缘扩散两道暖陶珊瑚色（`#E08A7B`）细光环，透明度 `0.55 -> 0`，无模态打断 |
| **轻气泡 / 弹幕进出** | `240ms` 入 / `300ms` 出 | `Curves.easeOutCubic` | 右侧滑入 `12dp` 淡入，停留 `3800ms` 后向上轻浮淡出 |
| **进度条追帧微指示** | `180ms` | `Curves.easeInOut` | `1.05x / 0.95x` 软追帧标签平滑淡入，回落死区 `<300ms` 后安静消失 |

**移动端触感反馈映射（`HapticFeedback`）**：
- 播放/暂停、倍速档位切换、锁房开关：`HapticFeedback.selectionClick()`
- 收到或发出双人 `POKE` 戳一戳：`HapticFeedback.mediumImpact()`（连续两次轻拍间隔 `90ms` 模拟轻戳感）
- 房主触发「先开播」或成员点击「一键追上大部队」：`HapticFeedback.lightImpact()`
- 加入失败 / 房间已锁拒绝 / 插件解析报错：`HapticFeedback.heavyImpact()`

---

## 3. Flutter 工程映射表（可直接落地）

Wave 2 可在 `lib/core/theme/cadence_theme.dart` 中直接落地下列结构，通过 `Theme.of(context).extension<CadenceTokens>()!` 获取所有语义 Token，并结合 `AnimatedTheme(duration: Duration(milliseconds: 320), curve: Curves.easeOutExpo)` 实现三模式无缝视觉换肤。

### 3.1 `ThemeExtension<CadenceTokens>` 与模式色板定义

```dart
import 'dart:ui' show FontFeature, lerpDouble;
import 'package:flutter/material.dart';
import '../protocol/ws_models.dart';

@immutable
class CadenceModePalette {
  final Color accent;
  final Color accentSoft;
  final Color accentSurface;
  final Color accentBorder;

  const CadenceModePalette({
    required this.accent,
    required this.accentSoft,
    required this.accentSurface,
    required this.accentBorder,
  });

  static const solo = CadenceModePalette(
    accent: Color(0xFFE6E4DF),
    accentSoft: Color(0xFF8FA89B),
    accentSurface: Color(0x1AE6E4DF),
    accentBorder: Color(0x2EE6E4DF),
  );

  static const duoPrivate = CadenceModePalette(
    accent: Color(0xFFE08A7B),
    accentSoft: Color(0xFFF4B8A8),
    accentSurface: Color(0x29E08A7B),
    accentBorder: Color(0x5CE08A7B),
  );

  static const partyRoom = CadenceModePalette(
    accent: Color(0xFF4CC9B0),
    accentSoft: Color(0xFF86DFCD),
    accentSurface: Color(0x264CC9B0),
    accentBorder: Color(0x574CC9B0),
  );

  static CadenceModePalette forMode(SessionMode mode) => switch (mode) {
        SessionMode.solo => solo,
        SessionMode.duoPrivate => duoPrivate,
        SessionMode.partyRoom => partyRoom,
      };

  static CadenceModePalette lerp(
    CadenceModePalette a,
    CadenceModePalette b,
    double t,
  ) {
    return CadenceModePalette(
      accent: Color.lerp(a.accent, b.accent, t)!,
      accentSoft: Color.lerp(a.accentSoft, b.accentSoft, t)!,
      accentSurface: Color.lerp(a.accentSurface, b.accentSurface, t)!,
      accentBorder: Color.lerp(a.accentBorder, b.accentBorder, t)!,
    );
  }
}

@immutable
class CadenceTokens extends ThemeExtension<CadenceTokens> {
  final Color surfaceCinema;
  final Color surfaceCanvas;
  final Color surfacePanel;
  final Color surfaceCard;
  final Color surfaceElevated;
  final Color surfaceInput;
  final Color overlayHud;
  final Color overlayHudStrong;
  final Color borderSubtle;
  final Color borderDefault;
  final Color textPrimary;
  final Color textSecondary;
  final Color textMuted;
  final Color semanticSuccess;
  final Color semanticWarning;
  final Color semanticDanger;
  final Color semanticInfo;
  final CadenceModePalette modePalette;
  final double radiusCard;
  final double radiusControl;

  const CadenceTokens({
    required this.surfaceCinema,
    required this.surfaceCanvas,
    required this.surfacePanel,
    required this.surfaceCard,
    required this.surfaceElevated,
    required this.surfaceInput,
    required this.overlayHud,
    required this.overlayHudStrong,
    required this.borderSubtle,
    required this.borderDefault,
    required this.textPrimary,
    required this.textSecondary,
    required this.textMuted,
    required this.semanticSuccess,
    required this.semanticWarning,
    required this.semanticDanger,
    required this.semanticInfo,
    required this.modePalette,
    this.radiusCard = 16,
    this.radiusControl = 12,
  });

  factory CadenceTokens.dark(SessionMode mode) => CadenceTokens(
        surfaceCinema: const Color(0xFF000000),
        surfaceCanvas: const Color(0xFF0B0C0F),
        surfacePanel: const Color(0xFF121419),
        surfaceCard: const Color(0xFF181B22),
        surfaceElevated: const Color(0xFF20242E),
        surfaceInput: const Color(0xFF14171D),
        overlayHud: const Color(0xBD0B0C0F),
        overlayHudStrong: const Color(0xE00B0C0F),
        borderSubtle: const Color(0x12FFFFFF),
        borderDefault: const Color(0x21FFFFFF),
        textPrimary: const Color(0xFFF2F1EE),
        textSecondary: const Color(0xFFA4A8B3),
        textMuted: const Color(0xFF747A88),
        semanticSuccess: const Color(0xFF52C997),
        semanticWarning: const Color(0xFFF0B44C),
        semanticDanger: const Color(0xFFE86B6B),
        semanticInfo: const Color(0xFF6BA6E8),
        modePalette: CadenceModePalette.forMode(mode),
      );

  /// 等宽数字样式辅助（用于所有时间戳、房间码、计数与倒计时）
  static const List<FontFeature> tabularFeatures = [
    FontFeature.tabularFigures(),
  ];

  /// 多人房 8 色精选成员色板
  static const List<Color> partyMemberColors = [
    Color(0xFF6CC4B2),
    Color(0xFFE39C7E),
    Color(0xFF7FAEE8),
    Color(0xFFD8B86A),
    Color(0xFFB89BE0),
    Color(0xFF8CC98A),
    Color(0xFFE38DA2),
    Color(0xFF8EC5D6),
  ];

  @override
  CadenceTokens copyWith({CadenceModePalette? modePalette}) {
    return CadenceTokens(
      surfaceCinema: surfaceCinema,
      surfaceCanvas: surfaceCanvas,
      surfacePanel: surfacePanel,
      surfaceCard: surfaceCard,
      surfaceElevated: surfaceElevated,
      surfaceInput: surfaceInput,
      overlayHud: overlayHud,
      overlayHudStrong: overlayHudStrong,
      borderSubtle: borderSubtle,
      borderDefault: borderDefault,
      textPrimary: textPrimary,
      textSecondary: textSecondary,
      textMuted: textMuted,
      semanticSuccess: semanticSuccess,
      semanticWarning: semanticWarning,
      semanticDanger: semanticDanger,
      semanticInfo: semanticInfo,
      modePalette: modePalette ?? this.modePalette,
      radiusCard: radiusCard,
      radiusControl: radiusControl,
    );
  }

  @override
  CadenceTokens lerp(ThemeExtension<CadenceTokens>? other, double t) {
    if (other is! CadenceTokens) return this;
    return copyWith(
      modePalette: CadenceModePalette.lerp(modePalette, other.modePalette, t),
    );
  }
}
```

### 3.2 `ColorScheme` 与 `ThemeData` 装配规范

```dart
ThemeData buildCadenceTheme(SessionMode mode) {
  final tokens = CadenceTokens.dark(mode);
  final accent = tokens.modePalette.accent;

  final colorScheme = ColorScheme.dark(
    brightness: Brightness.dark,
    primary: accent,
    onPrimary: const Color(0xFF0B0C0F),
    secondary: tokens.modePalette.accentSoft,
    onSecondary: const Color(0xFF0B0C0F),
    surface: tokens.surfaceCard,
    onSurface: tokens.textPrimary,
    surfaceContainerLowest: tokens.surfaceCanvas,
    surfaceContainerLow: tokens.surfacePanel,
    surfaceContainer: tokens.surfaceCard,
    surfaceContainerHigh: tokens.surfaceElevated,
    outline: tokens.borderDefault,
    outlineVariant: tokens.borderSubtle,
    error: tokens.semanticDanger,
    onError: const Color(0xFF0B0C0F),
  );

  return ThemeData(
    useMaterial3: true,
    brightness: Brightness.dark,
    colorScheme: colorScheme,
    scaffoldBackgroundColor: tokens.surfaceCanvas,
    dividerColor: tokens.borderSubtle,
    extensions: [tokens],
    cardTheme: CardThemeData(
      color: tokens.surfaceCard,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(tokens.radiusCard),
        side: BorderSide(color: tokens.borderSubtle),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: tokens.surfaceInput,
      hintStyle: TextStyle(color: tokens.textMuted, fontSize: 13.5),
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: BorderSide(color: tokens.borderSubtle),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: BorderSide(color: tokens.borderSubtle),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: BorderSide(color: accent, width: 1.4),
      ),
    ),
  );
}
```

---

## 4. 跨端响应式断点与输入范式规范

### 4.1 响应式断点表

| 断点类别 | 逻辑宽度 (`dp`) | 目标设备 | HomeHub 布局策略 | WatchPage 布局策略 |
| :--- | :--- | :--- | :--- | :--- |
| **Compact** | `< 600` | Android / iOS 竖屏手机 | 单栏纵向流 + 底部轻导航栏（片库 / 空间 / 插件）；搜索框吸顶 | 竖屏上方 16:9 播放 + 下方选集/同步信息；支持一键旋转全屏横屏 |
| **Medium** | `600 – 839` | 横屏手机 / 小平板 / 窄桌面窗 | 左侧窄 Rail（`64dp`）+ 右侧单/双栏流式排布 | 全屏影院画布，安全区自动避让刘海/圆角，热升级与选集使用右侧轻滑抽屉（`320dp`） |
| **Expanded** | `840 – 1199` | 平板横屏 / 常规桌面窗 | 左侧固定侧边栏（`220dp`）+ 主内容区双区（左 Solo 主流 `62%` / 右 Duo+Party 空间栏 `38%`） | 全屏/窗口影院画布，右侧滑出抽屉（`360dp`）叠加不挤占画面或可选并排侧栏 |
| **Wide Cinema** | `>= 1200` | Windows / macOS 宽屏桌面 | 左侧边栏（`236dp`）+ 内容最大宽度 `1160dp` 居中，保持舒适眼动视宽 | 完整桌面影院 HUD + 键盘快捷键提示 + 右侧可选常驻成员/选集面板 |

### 4.2 桌面端规范（Windows / macOS）

- **鼠标悬停显隐**：鼠标在视频区域静止 `3000ms` 后自动隐藏 HUD 与光标（`SystemMouseCursors.none`）；任意微移立即唤出；当焦点位于气泡输入框或打开热升级/选集抽屉时，锁定 HUD 常显。
- **核心快捷键矩阵**（基于 `CallbackShortcuts`，输入法聚焦 `TextField` 时自动屏蔽字母热键）：

| 快捷键 | 功能 | 三模式行为差异 |
| :--- | :--- | :--- |
| `Space` | 播放 / 暂停 | Solo/Duo/自由协同：同步生效；Party `HOST_ONLY` 普通成员：自动转入「本地暂离」并弹出追平条 |
| `←` / `→` | 后退 / 快进 `10s`（按住 `Shift` 为 `30s`） | 同上；`HOST_ONLY` 普通成员拖动触发本地暂离提示 |
| `↑` / `↓` | 音量 `+5%` / `-5%` | 始终纯本地生效，绝不广播 |
| `M` | 静音切换 | 纯本地生效 |
| `F` / 双击画面 | 全屏 / 退出全屏 | 纯本地生效 |
| `P` | 触发双人 `POKE` 戳一戳 | 仅 `DUO_PRIVATE` 生效，3s 节流 |
| `Enter` | 聚焦底部轻弹幕 / 悄悄话输入框 | 仅 `DUO_PRIVATE` 与 `PARTY_ROOM` 生效；`Esc` 失焦退出 |
| `R` | 一键追上大部队（`RESYNC_ME`） | 仅处于 `isDetached == true` 时生效 |
| `U` | 打开「拉人同看」热升级抽屉 | 仅 `SOLO` 模式生效 |

### 4.3 移动端规范（Android / iOS）

- **安全区（`SafeArea`）**：横屏全屏播放时，视频画布铺满至物理边缘（`MediaQuery.removePadding`），但顶部 HUD、右上轻弹幕、底部进度条必须严格遵守左右刘海与底部 Home Indicator 安全边距（最小水平 `16dp` + `viewPadding.left/right`，底部 `12dp` + `viewPadding.bottom`）。
- **播放手势分区（防误触设计）**：
  - 单击中央：显隐 HUD 控制栏；
  - 双击左侧 `30%` / 右侧 `30%`：后退 / 快进 `10s`（显示简洁圆形方向微提示，不弹出重弹窗）；
  - 双击中央 `40%`：播放 / 暂停；
  - 左侧纵向滑动：调节屏幕亮度；右侧纵向滑动：调节本地音量；
  - 横向长滑（任意区）：精确预览拖动进度（带大号 `tabular-nums` 目标时间与差值 `+00:24`）；
  - 长按屏幕任意处：临时 `2.0x` 倍速播放（**仅 Solo 模式生效**；同步房中长按不触发防破坏同步基准，或提示「同步模式请使用倍速按钮」）。
- **切后台与画中画（Lifecycle）**：当 App 进入 `paused / inactive` 时，立即通过 `notifyAppLifecycle(inBackground: true)` 通知服务端将本端标为 `BACKGROUND`，使多人缓冲屏障自动免等该成员；切回前台后若处于多人房，自动执行平滑追帧并在顶部轻提示 `已自动同步至房间最新进度`。
