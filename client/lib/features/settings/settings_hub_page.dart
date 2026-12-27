import 'dart:async';

import '../../core/comic/comic_models.dart';
import '../../core/config/app_config.dart';
import '../../core/config/room_preferences.dart';
import '../../core/platform/external_url_launcher.dart';
import '../../core/player/video_preferences.dart';
import '../../core/update/app_update_service.dart';
import '../../theme/apple_hig_widgets.dart';
import '../../theme/cadence_theme.dart';
import '../../theme/material_compat.dart';
import '../comic/comic_ui_models.dart';
import '../home/widgets/space_cards.dart' show showCadenceFormModal;
import 'widgets/app_update_sheet.dart';

enum SettingsCategory {
  appearance,
  videoPlayback,
  comicReading,
  roomsConnection,
  contentSafety,
  aboutData;

  String get title => switch (this) {
        SettingsCategory.appearance => '外观与显示',
        SettingsCategory.videoPlayback => '视频播放设置',
        SettingsCategory.comicReading => '漫画阅读设置',
        SettingsCategory.roomsConnection => '房间与连接',
        SettingsCategory.contentSafety => '扩展与内容安全',
        SettingsCategory.aboutData => '关于与数据',
      };

  IconData get icon => switch (this) {
        SettingsCategory.appearance => Icons.palette_outlined,
        SettingsCategory.videoPlayback => Icons.smart_display_outlined,
        SettingsCategory.comicReading => Icons.auto_stories_outlined,
        SettingsCategory.roomsConnection => Icons.hub_outlined,
        SettingsCategory.contentSafety => Icons.shield_outlined,
        SettingsCategory.aboutData => Icons.info_outline_rounded,
      };

  String get keyName => switch (this) {
        SettingsCategory.appearance => 'appearance',
        SettingsCategory.videoPlayback => 'video',
        SettingsCategory.comicReading => 'comic',
        SettingsCategory.roomsConnection => 'rooms',
        SettingsCategory.contentSafety => 'safety',
        SettingsCategory.aboutData => 'about',
      };

  Color badgeColor(ColorScheme cs, CadenceTokens tokens) => switch (this) {
        SettingsCategory.appearance => cs.primary,
        SettingsCategory.videoPlayback => cs.secondary,
        SettingsCategory.comicReading => tokens.semanticWarning,
        SettingsCategory.roomsConnection => tokens.semanticSuccess,
        SettingsCategory.contentSafety => cs.error,
        SettingsCategory.aboutData => const Color(0xFF8E8E93),
      };
}

/// Apple HIG Inset Grouped Settings hub (6 focused categories):
/// - Desktop (`>= 900dp`): macOS System Settings dual-pane split (`260dp`
///   sidebar + focused Inset Grouped detail pane)
/// - Mobile (`< 900dp`): iOS Settings Inset Grouped list pushing dedicated
///   sub-pages with full 48dp Android nav bar clearance
class SettingsHubPage extends StatefulWidget {
  final bool isDesktop;
  final bool isCompactLandscape;
  final String deviceId;
  final CadenceThemeController? themeController;
  final CadenceGridDensity gridDensity;
  final ValueChanged<CadenceGridDensity> onGridDensityChanged;
  final VideoPreferencesController videoPreferences;
  final ComicPreferences comicPreferences;
  final ValueChanged<ComicPreferences> onComicPreferencesChanged;
  final VoidCallback onResetComicPreferences;
  final RoomPreferencesController roomPreferences;
  final String effectiveServerUrl;
  final String effectiveNickname;
  final VoidCallback onOpenSyncConnectionDialog;
  final int soloHistoryCount;
  final int comicShelfCount;
  final int savedRoomsCount;
  final Future<void> Function()? onClearSavedRooms;
  final bool showNsfw;
  final bool Function()? showNsfwGetter;
  final ValueChanged<bool>? onShowNsfwChanged;
  final Widget? mobileThemeToggle;
  final Listenable? externalRefreshListenable;
  final AppUpdateService? appUpdateService;
  final ExternalUrlLauncher externalUrlLauncher;

  const SettingsHubPage({
    super.key,
    required this.isDesktop,
    required this.isCompactLandscape,
    required this.deviceId,
    required this.gridDensity,
    required this.onGridDensityChanged,
    required this.videoPreferences,
    required this.comicPreferences,
    required this.onComicPreferencesChanged,
    required this.onResetComicPreferences,
    required this.roomPreferences,
    required this.effectiveServerUrl,
    required this.effectiveNickname,
    required this.onOpenSyncConnectionDialog,
    this.themeController,
    this.soloHistoryCount = 0,
    this.comicShelfCount = 0,
    this.savedRoomsCount = 0,
    this.onClearSavedRooms,
    this.showNsfw = false,
    this.showNsfwGetter,
    this.onShowNsfwChanged,
    this.mobileThemeToggle,
    this.externalRefreshListenable,
    this.appUpdateService,
    this.externalUrlLauncher = const ExternalUrlLauncher(),
  });

  @override
  State<SettingsHubPage> createState() => _SettingsHubPageState();
}

class _SettingsHubPageState extends State<SettingsHubPage> {
  SettingsCategory _selected = SettingsCategory.appearance;
  late bool _fallbackShowNsfw;
  final ValueNotifier<int> _localRefreshTick = ValueNotifier<int>(0);

  @override
  void initState() {
    super.initState();
    _fallbackShowNsfw = widget.showNsfw;
  }

  @override
  void didUpdateWidget(covariant SettingsHubPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.showNsfw != widget.showNsfw) {
      _fallbackShowNsfw = widget.showNsfw;
    }
  }

  @override
  void dispose() {
    _localRefreshTick.dispose();
    super.dispose();
  }

  bool get _effectiveShowNsfw =>
      widget.showNsfwGetter?.call() ?? _fallbackShowNsfw;

  void _handleShowNsfwChanged(bool next) {
    final cb = widget.onShowNsfwChanged;
    if (cb == null) return;
    if (widget.showNsfwGetter == null) {
      _fallbackShowNsfw = next;
      _localRefreshTick.value++;
    }
    cb(next);
  }

  Listenable get _mergedListenable => Listenable.merge([
        _localRefreshTick,
        widget.videoPreferences,
        widget.roomPreferences,
        if (widget.themeController != null) widget.themeController!,
        if (widget.externalRefreshListenable != null)
          widget.externalRefreshListenable!,
      ]);

  String _subtitleFor(SettingsCategory category, ThemeData theme) {
    switch (category) {
      case SettingsCategory.appearance:
        final themeLabel = widget.themeController?.label ??
            (theme.brightness == Brightness.dark ? '暗黑' : '明亮');
        return '$themeLabel · 网格${widget.gridDensity.label}';
      case SettingsCategory.videoPlayback:
        final v = widget.videoPreferences.value;
        return '${v.defaultSpeed}x · 快进 ${v.seekStepSeconds}s · ${v.bufferProfile.label}缓冲';
      case SettingsCategory.comicReading:
        final c = widget.comicPreferences;
        final modeLabel = _readingModeFromLayout(c.layout).label;
        final paperLabel =
            ComicPaperThemePresetMapper.fromPreset(c.paperTheme).label;
        return '$modeLabel · $paperLabel · 预载 ${c.preloadAheadPages} 页';
      case SettingsCategory.roomsConnection:
        final server = widget.effectiveServerUrl.trim().isEmpty
            ? '未配置服务器'
            : '服务已配置';
        return '$server · ${widget.effectiveNickname}';
      case SettingsCategory.contentSafety:
        return _effectiveShowNsfw ? '会话级内容限制已放宽' : '已启用内容安全保护';
      case SettingsCategory.aboutData:
        return 'Cadence ${AppConfig.displayVersion} · ${widget.savedRoomsCount} 个房间';
    }
  }

  static ComicReadingMode _readingModeFromLayout(ComicLayout layout) =>
      switch (layout) {
        ComicLayout.strip => ComicReadingMode.webtoon,
        ComicLayout.spread => ComicReadingMode.doublePage,
        ComicLayout.leftToRight ||
        ComicLayout.rightToLeft =>
          ComicReadingMode.singlePage,
      };

  Future<void> _openMobileCategoryPage(SettingsCategory category) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => _MobileSettingsSubPage(
          category: category,
          refreshListenable: _mergedListenable,
          bodyBuilder: (subCtx) => _buildCategoryPanel(subCtx, category),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < 260 || constraints.maxHeight < 120) {
          return const SizedBox.shrink();
        }
        return AnimatedBuilder(
          animation: _mergedListenable,
          builder: (context, _) {
            if (widget.isDesktop) {
              return _buildDesktopSplit(context);
            }
            return _buildMobileCategoryList(context);
          },
        );
      },
    );
  }

  Widget _buildDesktopSplit(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = context.cadence;

    return Row(
      key: const ValueKey('settings_desktop_split'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          width: 260,
          child: ColoredBox(
            color: tokens.surfacePanel,
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(14, 20, 14, 24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(10, 0, 10, 14),
                    child: Text(
                      '设置',
                      style: CadenceTypography.title2(tokens),
                    ),
                  ),
                  for (final category in SettingsCategory.values) ...[
                    _DesktopCategoryTile(
                      key: ValueKey('settings_cat_${category.keyName}'),
                      category: category,
                      subtitle: _subtitleFor(category, theme),
                      selected: _selected == category,
                      onTap: () => setState(() => _selected = category),
                    ),
                    const SizedBox(height: 4),
                  ],
                ],
              ),
            ),
          ),
        ),
        const AppleHairlineDivider(axis: Axis.vertical),
        Expanded(
          child: SingleChildScrollView(
            key: ValueKey('settings_panel_${_selected.keyName}'),
            padding: const EdgeInsets.fromLTRB(32, 24, 32, 36),
            child: Align(
              alignment: Alignment.topLeft,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 640),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _selected.title,
                      style: CadenceTypography.title2(tokens),
                    ),
                    const SizedBox(height: 20),
                    _buildCategoryPanel(context, _selected),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildMobileCategoryList(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final tokens = context.cadence;
    final topPad = widget.isCompactLandscape ? 10.0 : 16.0;
    final bottomPad =
        (widget.isCompactLandscape ? 20.0 : 28.0) +
        cadenceExtraBottomClearance(context, includeKeyboard: false);

    Widget buildCategoryRow(SettingsCategory cat) {
      return AppleGroupedRow(
        key: ValueKey('settings_cat_${cat.keyName}'),
        icon: cat.icon,
        iconBackground: cat.badgeColor(colorScheme, tokens),
        iconColor: Colors.white,
        title: cat.title,
        subtitle: _subtitleFor(cat, theme),
        showChevron: true,
        onTap: () => unawaited(_openMobileCategoryPage(cat)),
      );
    }

    return SingleChildScrollView(
      key: const ValueKey('settings_mobile_categories'),
      padding: EdgeInsets.fromLTRB(16, topPad, 16, bottomPad),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 680),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: Row(
                  children: [
                    Text(
                      '设置',
                      style: CadenceTypography.largeTitle(
                        tokens,
                        compact: widget.isCompactLandscape,
                      ),
                    ),
                    const Spacer(),
                    if (widget.mobileThemeToggle != null)
                      widget.mobileThemeToggle!,
                  ],
                ),
              ),
              const SizedBox(height: 16),
              AppleGroupedSection(
                header: '偏好设置',
                dividerIndent: 56,
                children: [
                  buildCategoryRow(SettingsCategory.appearance),
                  buildCategoryRow(SettingsCategory.videoPlayback),
                  buildCategoryRow(SettingsCategory.comicReading),
                ],
              ),
              const SizedBox(height: 20),
              AppleGroupedSection(
                header: '房间与安全',
                dividerIndent: 56,
                children: [
                  buildCategoryRow(SettingsCategory.roomsConnection),
                  buildCategoryRow(SettingsCategory.contentSafety),
                ],
              ),
              const SizedBox(height: 20),
              AppleGroupedSection(
                header: '应用',
                dividerIndent: 56,
                children: [
                  buildCategoryRow(SettingsCategory.aboutData),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildCategoryPanel(BuildContext context, SettingsCategory category) {
    return switch (category) {
      SettingsCategory.appearance => _buildAppearancePanel(context),
      SettingsCategory.videoPlayback => _buildVideoPlaybackPanel(context),
      SettingsCategory.comicReading => _buildComicReadingPanel(context),
      SettingsCategory.roomsConnection => _buildRoomsConnectionPanel(context),
      SettingsCategory.contentSafety => _buildContentSafetyPanel(context),
      SettingsCategory.aboutData => _buildAboutDataPanel(context),
    };
  }

  Widget _buildAppearancePanel(BuildContext context) {
    final theme = Theme.of(context);
    final themeCtrl = widget.themeController;
    final selectedMode = themeCtrl?.themeMode ??
        (theme.brightness == Brightness.dark
            ? ThemeMode.dark
            : ThemeMode.light);

    final themeControl = AppleSlidingSegmentedControl<ThemeMode>(
      key: const ValueKey('settings_theme_mode_segmented'),
      expand: true,
      groupValue: selectedMode,
      onValueChanged: (mode) {
        if (themeCtrl != null) {
          unawaited(themeCtrl.setThemeMode(mode));
        }
      },
      children: const {
        ThemeMode.system: Text('跟随系统'),
        ThemeMode.light: Text('明亮'),
        ThemeMode.dark: Text('暗黑'),
      },
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AppleGroupedSection(
          header: '主题模式',
          footer: '暗黑模式采用 OLED 纯黑画布与深灰层级，切换后全局实时生效。',
          children: [
            Padding(
              padding: const EdgeInsets.all(14),
              child: themeCtrl == null
                  ? IgnorePointer(
                      child: Opacity(opacity: 0.5, child: themeControl),
                    )
                  : themeControl,
            ),
          ],
        ),
        const SizedBox(height: 20),
        AppleGroupedSection(
          header: '发现页网格密度',
          footer: '与发现页右上角显示选项实时双向同步。',
          children: [
            Padding(
              padding: const EdgeInsets.all(14),
              child: SizedBox(
                width: double.infinity,
                child: SegmentedButton<CadenceGridDensity>(
                  key: const ValueKey('settings_grid_density_segmented'),
                  showSelectedIcon: false,
                  segments: [
                    for (final d in CadenceGridDensity.values)
                      ButtonSegment<CadenceGridDensity>(
                        value: d,
                        label: Text(d.label),
                      ),
                  ],
                  selected: {widget.gridDensity},
                  onSelectionChanged: (sel) =>
                      widget.onGridDensityChanged(sel.first),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildVideoPlaybackPanel(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final tokens = context.cadence;
    final prefs = widget.videoPreferences.value;

    void update(VideoPreferences next) {
      unawaited(widget.videoPreferences.update(next));
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AppleGroupedSection(
          header: '播放控制',
          footer: '默认倍速仅在独看起播时自动应用，房内同步以房间权威倍速为准。',
          children: [
            Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('默认播放倍速', style: theme.textTheme.titleSmall),
                  const SizedBox(height: 12),
                  Wrap(
                    key: const ValueKey('settings_video_speed_group'),
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final speed in VideoPreferences.supportedSpeeds)
                        ChoiceChip(
                          key: ValueKey('settings_video_speed_$speed'),
                          selected: (prefs.defaultSpeed - speed).abs() < 0.01,
                          label: Text(
                            '${speed}x',
                            style: CadenceTypography.tabular(
                              theme.textTheme.labelMedium ?? const TextStyle(),
                            ),
                          ),
                          onSelected: (_) =>
                              update(prefs.copyWith(defaultSpeed: speed)),
                        ),
                    ],
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('快进 / 快退步长', style: theme.textTheme.titleSmall),
                  const SizedBox(height: 12),
                  AppleSlidingSegmentedControl<int>(
                    key: const ValueKey('settings_video_seek_step_segmented'),
                    expand: true,
                    groupValue: prefs.seekStepSeconds,
                    onValueChanged: (sec) =>
                        update(prefs.copyWith(seekStepSeconds: sec)),
                    children: {
                      for (final sec in VideoPreferences.supportedSeekSteps)
                        sec: Text(
                          '${sec}s',
                          key: ValueKey('settings_video_seek_$sec'),
                        ),
                    },
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 20),
        AppleGroupedSection(
          header: '播放行为',
          dividerIndent: 56,
          children: [
            _AppleSwitchRow(
              key: const ValueKey('settings_video_autoplay_next_switch'),
              icon: Icons.skip_next_rounded,
              iconBackground: colorScheme.primary,
              title: '自动连播下一集',
              subtitle: '当前剧集播放完毕后自动切换至下一集',
              value: prefs.autoPlayNextEpisode,
              onChanged: (v) =>
                  update(prefs.copyWith(autoPlayNextEpisode: v)),
            ),
            _AppleSwitchRow(
              key: const ValueKey('settings_video_remember_progress_switch'),
              icon: Icons.history_rounded,
              iconBackground: colorScheme.secondary,
              title: '独看自动续播上次进度',
              subtitle: '关闭后独看影片每次从头开始播放',
              value: prefs.rememberSoloProgress,
              onChanged: (v) =>
                  update(prefs.copyWith(rememberSoloProgress: v)),
            ),
            _AppleSwitchRow(
              key: const ValueKey('settings_video_autohide_hud_switch'),
              icon: Icons.visibility_off_outlined,
              iconBackground: const Color(0xFF8E8E93),
              title: '播放中自动隐藏控制栏',
              subtitle: '开启后 3 秒无操作自动淡出视频浮层',
              value: prefs.autoHideHud,
              onChanged: (v) => update(prefs.copyWith(autoHideHud: v)),
            ),
          ],
        ),
        const SizedBox(height: 20),
        AppleGroupedSection(
          header: '缓冲与预加载',
          footer: '按内存预算调节前向预读（省流 / 均衡默认 / 流畅大缓存），切换即时生效。',
          children: [
            Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('视频缓冲策略', style: theme.textTheme.titleSmall),
                  const SizedBox(height: 12),
                  AppleSlidingSegmentedControl<VideoBufferProfile>(
                    key: const ValueKey(
                      'settings_video_buffer_profile_segmented',
                    ),
                    expand: true,
                    groupValue: prefs.bufferProfile,
                    onValueChanged: (profile) =>
                        update(prefs.copyWith(bufferProfile: profile)),
                    children: {
                      for (final profile in VideoBufferProfile.values)
                        profile: Text(
                          profile.label,
                          key: ValueKey(
                            'settings_video_buffer_${profile.name}',
                          ),
                        ),
                    },
                  ),
                ],
              ),
            ),
            _AppleSwitchRow(
              key: const ValueKey('settings_video_preload_next_switch'),
              icon: Icons.bolt_rounded,
              iconBackground: tokens.semanticWarning,
              title: '自动预解析下一集',
              subtitle: '临近尾声时静默预解同线路下一集流地址，切集更快',
              value: prefs.preloadNextEpisode,
              onChanged: (v) =>
                  update(prefs.copyWith(preloadNextEpisode: v)),
            ),
          ],
        ),
        const SizedBox(height: 14),
        Align(
          alignment: Alignment.centerRight,
          child: TextButton.icon(
            key: const ValueKey('settings_video_reset_btn'),
            onPressed: () => unawaited(widget.videoPreferences.reset()),
            icon: const Icon(Icons.restart_alt_rounded, size: 18),
            label: const Text('恢复视频播放默认设置'),
          ),
        ),
      ],
    );
  }

  Widget _buildComicReadingPanel(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final tokens = context.cadence;
    final prefs = widget.comicPreferences;
    final readingMode = _readingModeFromLayout(prefs.layout);
    final direction = prefs.layout == ComicLayout.rightToLeft
        ? ComicReadingDirection.rtl
        : ComicReadingDirection.ltr;
    final paperTheme = ComicPaperThemePresetMapper.fromPreset(prefs.paperTheme);

    void setReadingMode(ComicReadingMode mode) {
      final nextLayout = switch (mode) {
        ComicReadingMode.webtoon => ComicLayout.strip,
        ComicReadingMode.doublePage => ComicLayout.spread,
        ComicReadingMode.singlePage =>
          prefs.layout == ComicLayout.rightToLeft
              ? ComicLayout.rightToLeft
              : ComicLayout.leftToRight,
      };
      widget.onComicPreferencesChanged(prefs.copyWith(layout: nextLayout));
    }

    void setDirection(ComicReadingDirection dir) {
      final nextLayout = dir == ComicReadingDirection.rtl
          ? ComicLayout.rightToLeft
          : ComicLayout.leftToRight;
      widget.onComicPreferencesChanged(prefs.copyWith(layout: nextLayout));
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AppleGroupedSection(
          header: '阅读布局与纸色',
          footer: '与漫画阅读器内抽屉设置实时双向同步。',
          children: [
            Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('默认阅读模式', style: theme.textTheme.titleSmall),
                  const SizedBox(height: 12),
                  SizedBox(
                    width: double.infinity,
                    child: SegmentedButton<ComicReadingMode>(
                      key: const ValueKey('settings_reading_mode_segmented'),
                      showSelectedIcon: false,
                      segments: const [
                        ButtonSegment(
                          value: ComicReadingMode.webtoon,
                          label: Text('条漫'),
                        ),
                        ButtonSegment(
                          value: ComicReadingMode.singlePage,
                          label: Text('单页'),
                        ),
                        ButtonSegment(
                          value: ComicReadingMode.doublePage,
                          label: Text('双页'),
                        ),
                      ],
                      selected: {readingMode},
                      onSelectionChanged: (sel) => setReadingMode(sel.first),
                    ),
                  ),
                ],
              ),
            ),
            if (readingMode != ComicReadingMode.webtoon)
              Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('单页翻页方向', style: theme.textTheme.titleSmall),
                    const SizedBox(height: 10),
                    AppleSlidingSegmentedControl<ComicReadingDirection>(
                      key: const ValueKey(
                        'settings_comic_direction_segmented',
                      ),
                      expand: true,
                      groupValue: direction,
                      onValueChanged: setDirection,
                      children: const {
                        ComicReadingDirection.ltr: Text('从左到右'),
                        ComicReadingDirection.rtl: Text('从右到左'),
                      },
                    ),
                  ],
                ),
              ),
            Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('画面适配', style: theme.textTheme.titleSmall),
                  const SizedBox(height: 10),
                  Wrap(
                    key: const ValueKey('settings_comic_fit_group'),
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final fit in ComicFit.values)
                        ChoiceChip(
                          key: ValueKey('settings_comic_fit_${fit.name}'),
                          selected: prefs.fit == fit,
                          label: Text(_fitLabel(fit)),
                          onSelected: (_) => widget.onComicPreferencesChanged(
                            prefs.copyWith(fit: fit),
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('阅读背景纸色', style: theme.textTheme.titleSmall),
                  const SizedBox(height: 10),
                  Wrap(
                    key: const ValueKey('settings_comic_paper_group'),
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final paper in ComicPaperTheme.values)
                        ChoiceChip(
                          key: ValueKey('settings_comic_paper_${paper.name}'),
                          selected: paperTheme == paper,
                          label: Text(paper.label),
                          avatar: Container(
                            width: 14,
                            height: 14,
                            decoration: BoxDecoration(
                              color: paper.resolveBackgroundColor(colorScheme),
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: colorScheme.outline,
                                width: CadenceTokens.hairlineWidth,
                              ),
                            ),
                          ),
                          onSelected: (_) => widget.onComicPreferencesChanged(
                            prefs.copyWith(paperTheme: paper.toPreset()),
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 20),
        AppleGroupedSection(
          header: '阅读体验',
          dividerIndent: 56,
          children: [
            _AppleSwitchRow(
              key: const ValueKey('settings_comic_single_cover_switch'),
              icon: Icons.menu_book_outlined,
              iconBackground: colorScheme.primary,
              title: '双页封面单页偏移',
              subtitle: '首页单独展示，避免跨页分镜错位',
              value: prefs.singleCover,
              onChanged: (v) => widget.onComicPreferencesChanged(
                prefs.copyWith(singleCover: v),
              ),
            ),
            _AppleSwitchRow(
              key: const ValueKey('settings_corner_badge_switch'),
              icon: Icons.pin_outlined,
              iconBackground: const Color(0xFF8E8E93),
              title: '显示角落页码微标',
              subtitle: '收起 HUD 时在角落保留轻淡页码',
              value: prefs.showCornerPageBadge,
              onChanged: (v) => widget.onComicPreferencesChanged(
                prefs.copyWith(showCornerPageBadge: v),
              ),
            ),
          ],
        ),
        const SizedBox(height: 20),
        AppleGroupedSection(
          header: '预加载与预取',
          footer: '翻页时提前在后台下载后续页图，与阅读器内设置双向实时同步。',
          children: [
            Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('向后预加载页数', style: theme.textTheme.titleSmall),
                  const SizedBox(height: 12),
                  AppleSlidingSegmentedControl<int>(
                    key: const ValueKey(
                      'settings_comic_preload_ahead_segmented',
                    ),
                    expand: true,
                    groupValue: prefs.preloadAheadPages,
                    onValueChanged: (count) => widget.onComicPreferencesChanged(
                      prefs.copyWith(preloadAheadPages: count),
                    ),
                    children: {
                      for (final count
                          in ComicPreferences.supportedPreloadAheadPages)
                        count: Text(
                          '$count 页',
                          key: ValueKey('settings_comic_preload_$count'),
                        ),
                    },
                  ),
                ],
              ),
            ),
            _AppleSwitchRow(
              key: const ValueKey('settings_comic_prefetch_next_switch'),
              icon: Icons.fast_forward_rounded,
              iconBackground: tokens.semanticWarning,
              title: '自动预取下一话',
              subtitle: '读至当前话末页附近时后台预热下一话前几页',
              value: prefs.prefetchNextChapter,
              onChanged: (v) => widget.onComicPreferencesChanged(
                prefs.copyWith(prefetchNextChapter: v),
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        Align(
          alignment: Alignment.centerRight,
          child: TextButton.icon(
            key: const ValueKey('settings_comic_reset_btn'),
            onPressed: widget.onResetComicPreferences,
            icon: const Icon(Icons.restart_alt_rounded, size: 18),
            label: const Text('恢复漫画阅读默认设置'),
          ),
        ),
      ],
    );
  }

  Widget _buildRoomsConnectionPanel(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final tokens = context.cadence;
    final roomPrefs = widget.roomPreferences.value;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AppleGroupedSection(
          header: '同步连接',
          dividerIndent: 56,
          children: [
            AppleGroupedRow(
              key: const ValueKey('settings_server_url_tile'),
              icon: Icons.dns_outlined,
              iconBackground: tokens.semanticSuccess,
              title: '中转服务器地址',
              subtitle: widget.effectiveServerUrl.trim().isEmpty
                  ? '未配置（支持 HTTP/HTTPS 与 /cadence 子路径）'
                  : widget.effectiveServerUrl,
              showChevron: true,
              onTap: widget.onOpenSyncConnectionDialog,
            ),
            AppleGroupedRow(
              key: const ValueKey('settings_nickname_tile'),
              icon: Icons.person_outline_rounded,
              iconBackground: colorScheme.primary,
              title: '默认昵称',
              trailingText: widget.effectiveNickname,
              showChevron: true,
              onTap: widget.onOpenSyncConnectionDialog,
            ),
          ],
        ),
        const SizedBox(height: 20),
        AppleGroupedSection(
          header: '情侣房互动',
          dividerIndent: 56,
          children: [
            _AppleSwitchRow(
              key: const ValueKey('settings_duo_effects_switch'),
              icon: Icons.favorite_rounded,
              iconBackground: colorScheme.tertiary,
              title: '情侣房亲密互动动效',
              subtitle: '开启后展示柔光飘浮反应与动效；关闭后仅保留极简文字提示',
              value: roomPrefs.duoIntimateEffectsEnabled,
              onChanged: (v) => unawaited(
                widget.roomPreferences.update(
                  roomPrefs.copyWith(duoIntimateEffectsEnabled: v),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildContentSafetyPanel(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final tokens = context.cadence;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AppleGroupedSection(
          header: '成人扩展访问控制',
          footer:
              '默认隐藏 18+ 成人扩展。开启后仅本次会话有效，重启应用自动恢复关闭；关闭瞬间将立即隐藏所有 18+ 扩展、中止在途请求并停止正在播放的 18+ 内容。',
          dividerIndent: 56,
          children: [
            _AppleSwitchRow(
              key: const ValueKey('settings_show_nsfw_switch'),
              icon: Icons.shield_outlined,
              iconBackground: colorScheme.error,
              title: '显示 18+ 成人扩展（NSFW）',
              subtitle: '仅本次会话生效，绝不持久化保存',
              value: _effectiveShowNsfw,
              onChanged: widget.onShowNsfwChanged == null
                  ? null
                  : _handleShowNsfwChanged,
            ),
          ],
        ),
        const SizedBox(height: 20),
        AppleGroupedSection(
          header: '安全保护说明',
          dividerIndent: 56,
          children: [
            AppleGroupedRow(
              icon: Icons.lock_outline_rounded,
              iconBackground: colorScheme.primary,
              title: '冷启动默认关闭',
              subtitle: '应用每次重启均自动恢复隐藏状态，不写入本地配置',
            ),
            AppleGroupedRow(
              icon: Icons.bolt_rounded,
              iconBackground: tokens.semanticWarning,
              title: '关闭即全链路撤权',
              subtitle: '立即隐藏扩展与收藏命中、中止在途请求并停播当前内容',
            ),
            AppleGroupedRow(
              icon: Icons.verified_user_outlined,
              iconBackground: tokens.semanticSuccess,
              title: 'HTTPS 扩展仓库校验',
              subtitle: '所有扩展均通过 HTTPS 仓库按需安装并核验 SHA-256 签名',
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildAboutDataPanel(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AppleGroupedSection(
          header: '应用信息',
          dividerIndent: 56,
          children: [
            AppleGroupedRow(
              icon: Icons.play_arrow_rounded,
              iconBackground: colorScheme.primary,
              title: 'Cadence',
              subtitle: '跨端同步影音与漫画播放器',
              trailingText: AppConfig.displayVersion,
            ),
            _CheckUpdateRow(
              service: widget.appUpdateService,
              launcher: widget.externalUrlLauncher,
            ),
            AppleGroupedRow(
              icon: Icons.perm_device_info_rounded,
              iconBackground: const Color(0xFF8E8E93),
              title: '设备标识',
              trailingText: widget.deviceId,
            ),
          ],
        ),
        const SizedBox(height: 20),
        AppleGroupedSection(
          header: '本地数据',
          dividerIndent: 56,
          children: [
            AppleGroupedRow(
              icon: Icons.storage_outlined,
              iconBackground: colorScheme.secondary,
              title: '本地记录概览',
              subtitle:
                  '独看记录 ${widget.soloHistoryCount} 条 · 漫画书架 ${widget.comicShelfCount} 部 · 已存房间 ${widget.savedRoomsCount} 个',
            ),
            if (widget.onClearSavedRooms != null)
              AppleGroupedRow(
                key: const ValueKey('settings_clear_rooms_btn'),
                icon: Icons.delete_outline_rounded,
                iconBackground: colorScheme.error,
                title: '清空本机已保存房间列表',
                titleColor: colorScheme.error,
                subtitle: '仅移除本机凭证与缓存记录，不影响服务端状态',
                onTap: () => unawaited(_confirmClearRooms(context)),
              ),
          ],
        ),
        const SizedBox(height: 20),
        const AppleGroupedSection(
          header: '开源致谢',
          dividerIndent: 56,
          children: [
            AppleGroupedRow(
              icon: Icons.code_rounded,
              iconBackground: Color(0xFF8E8E93),
              title: '开源技术栈',
              subtitle: '基于 Flutter、media_kit、QuickJS 与 Go 构建',
            ),
          ],
        ),
      ],
    );
  }

  Future<void> _confirmClearRooms(BuildContext context) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        title: const Text('清空本机已保存房间？'),
        content: const Text('将删除本机保存的所有房间凭证与列表缓存，之后可通过邀请码重新加入。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogCtx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            key: const ValueKey('settings_clear_rooms_confirm_btn'),
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(dialogCtx).colorScheme.error,
              foregroundColor: Theme.of(dialogCtx).colorScheme.onError,
            ),
            onPressed: () => Navigator.of(dialogCtx).pop(true),
            child: const Text('确认清空'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await widget.onClearSavedRooms?.call();
    }
  }

  static String _fitLabel(ComicFit fit) => switch (fit) {
        ComicFit.width => '适宽',
        ComicFit.height => '适高',
        ComicFit.contain => '完整',
        ComicFit.original => '原图',
      };
}

class _AppleSwitchRow extends StatelessWidget {
  final IconData icon;
  final Color iconBackground;
  final String title;
  final String? subtitle;
  final bool value;
  final ValueChanged<bool>? onChanged;

  const _AppleSwitchRow({
    super.key,
    required this.icon,
    required this.iconBackground,
    required this.title,
    this.subtitle,
    required this.value,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return AppleGroupedRow(
      icon: icon,
      iconBackground: iconBackground,
      iconColor: Colors.white,
      title: title,
      subtitle: subtitle,
      onTap: onChanged == null ? null : () => onChanged!(!value),
      trailing: CupertinoSwitch(
        value: value,
        onChanged: onChanged,
      ),
    );
  }
}

class _DesktopCategoryTile extends StatelessWidget {
  final SettingsCategory category;
  final String subtitle;
  final bool selected;
  final VoidCallback onTap;

  const _DesktopCategoryTile({
    super.key,
    required this.category,
    required this.subtitle,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final tokens = context.cadence;
    final isDark = theme.brightness == Brightness.dark;
    final bgColor = selected
        ? (isDark
            ? colorScheme.primary.withValues(alpha: 0.20)
            : colorScheme.primaryContainer.withValues(alpha: 0.78))
        : Colors.transparent;

    return Material(
      color: bgColor,
      borderRadius: BorderRadius.circular(10),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
          child: Row(
            children: [
              Container(
                width: 28,
                height: 28,
                decoration: BoxDecoration(
                  color: category.badgeColor(colorScheme, tokens),
                  borderRadius: BorderRadius.circular(7),
                ),
                alignment: Alignment.center,
                child: Icon(
                  category.icon,
                  size: 16,
                  color: Colors.white,
                ),
              ),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      category.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelLarge?.copyWith(
                        fontSize: 14,
                        fontWeight:
                            selected ? FontWeight.w600 : FontWeight.w500,
                        color: selected
                            ? colorScheme.primary
                            : colorScheme.onSurface,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelSmall?.copyWith(
                        fontSize: 11.5,
                        color: selected
                            ? colorScheme.primary.withValues(alpha: 0.80)
                            : colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CheckUpdateRow extends StatefulWidget {
  final AppUpdateService? service;
  final ExternalUrlLauncher launcher;

  const _CheckUpdateRow({required this.service, required this.launcher});

  @override
  State<_CheckUpdateRow> createState() => _CheckUpdateRowState();
}

class _CheckUpdateRowState extends State<_CheckUpdateRow> {
  static final _defaultService = AppUpdateService();
  bool _checking = false;
  bool _upToDate = false;

  Future<void> _check() async {
    if (_checking) return;
    setState(() {
      _checking = true;
      _upToDate = false;
    });
    final result = await (widget.service ?? _defaultService).checkForUpdate();
    if (!mounted) return;
    setState(() {
      _checking = false;
      _upToDate = result.status == AppUpdateCheckStatus.upToDate;
    });
    if (_upToDate || ModalRoute.of(context)?.isCurrent != true) return;
    final launcher = widget.launcher;
    final retry = await showCadenceFormModal<bool>(
      context: context,
      builder: (_) => AppUpdateSheet(result: result, launcher: launcher),
    );
    if (mounted && retry == true) await _check();
  }

  @override
  Widget build(BuildContext context) {
    return AppleGroupedRow(
      icon: Icons.system_update_alt_rounded,
      iconBackground: Theme.of(context).colorScheme.primary,
      title: '检查更新',
      subtitle: _upToDate ? '当前已是最新版本 ${AppConfig.displayVersion}' : null,
      trailing: _checking
          ? const SizedBox.square(
              dimension: 18,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                semanticsLabel: '正在检查更新',
              ),
            )
          : null,
      onTap: _checking ? null : _check,
    );
  }
}

class _MobileSettingsSubPage extends StatelessWidget {
  final SettingsCategory category;
  final Listenable refreshListenable;
  final WidgetBuilder bodyBuilder;

  const _MobileSettingsSubPage({
    required this.category,
    required this.refreshListenable,
    required this.bodyBuilder,
  });

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < 260 || constraints.maxHeight < 120) {
          return const SizedBox.shrink();
        }
        return Scaffold(
          appBar: AppBar(
            title: Text(category.title),
            bottom: const PreferredSize(
              preferredSize: Size.fromHeight(CadenceTokens.hairlineWidth),
              child: AppleHairlineDivider(),
            ),
          ),
          body: AnimatedBuilder(
            animation: refreshListenable,
            builder: (context, _) {
              final extraBottom = cadenceExtraBottomClearance(
                context,
                includeKeyboard: false,
              );
              return SafeArea(
                top: false,
                child: SingleChildScrollView(
                  key: ValueKey('settings_subpage_${category.keyName}'),
                  padding: EdgeInsets.fromLTRB(16, 16, 16, 28 + extraBottom),
                  child: bodyBuilder(context),
                ),
              );
            },
          ),
        );
      },
    );
  }
}
