import 'dart:async';

import '../../core/comic/comic_models.dart';
import '../../core/config/room_preferences.dart';
import '../../core/player/video_preferences.dart';
import '../../theme/cadence_theme.dart';
import '../../theme/material_compat.dart';
import '../comic/comic_ui_models.dart';

enum SettingsCategory {
  appearance,
  videoPlayback,
  comicReading,
  roomsConnection,
  aboutData;

  String get title => switch (this) {
        SettingsCategory.appearance => '外观与显示',
        SettingsCategory.videoPlayback => '视频播放设置',
        SettingsCategory.comicReading => '漫画阅读设置',
        SettingsCategory.roomsConnection => '房间与连接',
        SettingsCategory.aboutData => '关于与数据',
      };

  IconData get icon => switch (this) {
        SettingsCategory.appearance => Icons.palette_outlined,
        SettingsCategory.videoPlayback => Icons.smart_display_outlined,
        SettingsCategory.comicReading => Icons.auto_stories_outlined,
        SettingsCategory.roomsConnection => Icons.hub_outlined,
        SettingsCategory.aboutData => Icons.info_outline_rounded,
      };

  String get keyName => switch (this) {
        SettingsCategory.appearance => 'appearance',
        SettingsCategory.videoPlayback => 'video',
        SettingsCategory.comicReading => 'comic',
        SettingsCategory.roomsConnection => 'rooms',
        SettingsCategory.aboutData => 'about',
      };
}

/// Mihon-grade 5-category split Settings hub:
/// - Desktop (`>= 900dp`): left 248dp category list + right focused detail pane
/// - Mobile (`< 900dp`): clean 5-item category list pushing dedicated sub-pages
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
  final ValueChanged<bool>? onShowNsfwChanged;
  final Widget? mobileThemeToggle;
  final Listenable? externalRefreshListenable;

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
    this.onShowNsfwChanged,
    this.mobileThemeToggle,
    this.externalRefreshListenable,
  });

  @override
  State<SettingsHubPage> createState() => _SettingsHubPageState();
}

class _SettingsHubPageState extends State<SettingsHubPage> {
  SettingsCategory _selected = SettingsCategory.appearance;

  Listenable get _mergedListenable => Listenable.merge([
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
        return widget.showNsfw
            ? '$themeLabel · 网格${widget.gridDensity.label} · 显示 18+'
            : '$themeLabel · 网格${widget.gridDensity.label}';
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
      case SettingsCategory.aboutData:
        return 'Cadence v0.3 · ${widget.savedRoomsCount} 个房间';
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
    final colorScheme = theme.colorScheme;

    return Row(
      key: const ValueKey('settings_desktop_split'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          width: 248,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 20, 12, 24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.only(left: 10, bottom: 16),
                  child: Text('设置', style: theme.textTheme.headlineSmall),
                ),
                for (final category in SettingsCategory.values) ...[
                  _DesktopCategoryTile(
                    key: ValueKey('settings_cat_${category.keyName}'),
                    category: category,
                    subtitle: _subtitleFor(category, theme),
                    selected: _selected == category,
                    onTap: () => setState(() => _selected = category),
                  ),
                  const SizedBox(height: 6),
                ],
              ],
            ),
          ),
        ),
        VerticalDivider(
          width: 1,
          thickness: 1,
          color: colorScheme.outlineVariant.withValues(alpha: 0.6),
        ),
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
                    Text(_selected.title, style: theme.textTheme.titleLarge),
                    const SizedBox(height: 18),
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
    final topPad = widget.isCompactLandscape ? 10.0 : 16.0;
    final bottomPad =
        (widget.isCompactLandscape ? 20.0 : 28.0) +
        cadenceExtraBottomClearance(context, includeKeyboard: false);

    return SingleChildScrollView(
      key: const ValueKey('settings_mobile_categories'),
      padding: EdgeInsets.fromLTRB(16, topPad, 16, bottomPad),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 680),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Text('设置', style: theme.textTheme.headlineSmall),
                  const Spacer(),
                  if (widget.mobileThemeToggle != null)
                    widget.mobileThemeToggle!,
                ],
              ),
              const SizedBox(height: 16),
              Material(
                color: colorScheme.surfaceContainerLow,
                borderRadius: BorderRadius.circular(18),
                clipBehavior: Clip.antiAlias,
                child: Column(
                  children: [
                    for (var i = 0; i < SettingsCategory.values.length; i++) ...[
                      if (i > 0)
                        const Divider(height: 1, indent: 56, endIndent: 16),
                      Builder(
                        builder: (context) {
                          final cat = SettingsCategory.values[i];
                          return ListTile(
                            key: ValueKey('settings_cat_${cat.keyName}'),
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 6,
                            ),
                            leading: Container(
                              width: 38,
                              height: 38,
                              decoration: BoxDecoration(
                                color: colorScheme.surfaceContainerHigh,
                                borderRadius: BorderRadius.circular(11),
                              ),
                              child: Icon(
                                cat.icon,
                                size: 20,
                                color: colorScheme.primary,
                              ),
                            ),
                            title: Text(
                              cat.title,
                              style: theme.textTheme.titleSmall,
                            ),
                            subtitle: Text(
                              _subtitleFor(cat, theme),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodySmall,
                            ),
                            trailing: const Icon(Icons.chevron_right_rounded),
                            onTap: () => unawaited(_openMobileCategoryPage(cat)),
                          );
                        },
                      ),
                    ],
                  ],
                ),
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
      SettingsCategory.aboutData => _buildAboutDataPanel(context),
    };
  }

  Widget _buildAppearancePanel(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final themeCtrl = widget.themeController;
    final selectedMode = themeCtrl?.themeMode ??
        (theme.brightness == Brightness.dark
            ? ThemeMode.dark
            : ThemeMode.light);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _SettingsCard(
          children: [
            Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('主题模式', style: theme.textTheme.titleSmall),
                  const SizedBox(height: 12),
                  SizedBox(
                    width: double.infinity,
                    child: SegmentedButton<ThemeMode>(
                      key: const ValueKey('settings_theme_mode_segmented'),
                      segments: const [
                        ButtonSegment<ThemeMode>(
                          value: ThemeMode.system,
                          icon: Icon(Icons.brightness_auto_outlined, size: 17),
                          label: Text('跟随系统'),
                        ),
                        ButtonSegment<ThemeMode>(
                          value: ThemeMode.light,
                          icon: Icon(Icons.light_mode_outlined, size: 17),
                          label: Text('明亮'),
                        ),
                        ButtonSegment<ThemeMode>(
                          value: ThemeMode.dark,
                          icon: Icon(Icons.dark_mode_outlined, size: 17),
                          label: Text('暗黑'),
                        ),
                      ],
                      selected: {selectedMode},
                      onSelectionChanged: themeCtrl == null
                          ? null
                          : (selection) => unawaited(
                                themeCtrl.setThemeMode(selection.first),
                              ),
                    ),
                  ),
                ],
              ),
            ),
            const Divider(height: 1, indent: 16, endIndent: 16),
            Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('发现页网格密度', style: theme.textTheme.titleSmall),
                  const SizedBox(height: 4),
                  Text(
                    '与发现页右上角显示选项实时双向同步',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 12),
                  SizedBox(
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
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        _SettingsCard(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
              child: Text(
                '内容与扩展',
                style: theme.textTheme.labelLarge?.copyWith(
                  color: colorScheme.primary,
                ),
              ),
            ),
            SwitchListTile(
              key: const ValueKey('settings_show_nsfw_switch'),
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 16,
                vertical: 4,
              ),
              secondary: const Icon(Icons.visibility_outlined),
              title: const Text('显示 18+ 成人扩展（NSFW）'),
              subtitle: const Text(
                '仅本次会话生效，重启后自动恢复关闭；关闭后立即隐藏并停播 18+ 扩展',
              ),
              value: widget.showNsfw,
              onChanged: widget.onShowNsfwChanged,
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildVideoPlaybackPanel(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final prefs = widget.videoPreferences.value;

    void update(VideoPreferences next) {
      unawaited(widget.videoPreferences.update(next));
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _SettingsCard(
          children: [
            Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('默认播放倍速', style: theme.textTheme.titleSmall),
                  const SizedBox(height: 4),
                  Text(
                    '独看起播时自动应用，房内同步以房间权威倍速为准',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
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
            const Divider(height: 1, indent: 16, endIndent: 16),
            Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('快进 / 快退步长', style: theme.textTheme.titleSmall),
                  const SizedBox(height: 12),
                  SizedBox(
                    width: double.infinity,
                    child: SegmentedButton<int>(
                      key: const ValueKey('settings_video_seek_step_segmented'),
                      showSelectedIcon: false,
                      segments: [
                        for (final sec in VideoPreferences.supportedSeekSteps)
                          ButtonSegment<int>(
                            value: sec,
                            label: Text(
                              '${sec}s',
                              key: ValueKey('settings_video_seek_$sec'),
                            ),
                          ),
                      ],
                      selected: {prefs.seekStepSeconds},
                      onSelectionChanged: (sel) =>
                          update(prefs.copyWith(seekStepSeconds: sel.first)),
                    ),
                  ),
                ],
              ),
            ),
            const Divider(height: 1, indent: 16, endIndent: 16),
            SwitchListTile(
              key: const ValueKey('settings_video_autoplay_next_switch'),
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 16,
                vertical: 2,
              ),
              secondary: const Icon(Icons.skip_next_rounded),
              title: const Text('自动连播下一集'),
              subtitle: const Text('当前剧集播放完毕后自动切换至下一集'),
              value: prefs.autoPlayNextEpisode,
              onChanged: (v) =>
                  update(prefs.copyWith(autoPlayNextEpisode: v)),
            ),
            const Divider(height: 1, indent: 16, endIndent: 16),
            SwitchListTile(
              key: const ValueKey('settings_video_remember_progress_switch'),
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 16,
                vertical: 2,
              ),
              secondary: const Icon(Icons.history_rounded),
              title: const Text('独看自动续播上次进度'),
              subtitle: const Text('关闭后独看影片每次从头开始播放'),
              value: prefs.rememberSoloProgress,
              onChanged: (v) =>
                  update(prefs.copyWith(rememberSoloProgress: v)),
            ),
            const Divider(height: 1, indent: 16, endIndent: 16),
            SwitchListTile(
              key: const ValueKey('settings_video_autohide_hud_switch'),
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 16,
                vertical: 2,
              ),
              secondary: const Icon(Icons.visibility_off_outlined),
              title: const Text('播放中自动隐藏控制栏'),
              subtitle: const Text('开启后 3 秒无操作自动淡出视频浮层'),
              value: prefs.autoHideHud,
              onChanged: (v) => update(prefs.copyWith(autoHideHud: v)),
            ),
            const Divider(height: 1, indent: 16, endIndent: 16),
            Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('视频缓冲策略', style: theme.textTheme.titleSmall),
                  const SizedBox(height: 4),
                  Text(
                    '按内存预算调节前向预读（省流 / 均衡默认 / 流畅大缓存），切换即时生效',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 12),
                  SizedBox(
                    width: double.infinity,
                    child: SegmentedButton<VideoBufferProfile>(
                      key: const ValueKey(
                        'settings_video_buffer_profile_segmented',
                      ),
                      showSelectedIcon: false,
                      segments: [
                        for (final profile in VideoBufferProfile.values)
                          ButtonSegment<VideoBufferProfile>(
                            value: profile,
                            label: Text(
                              profile.label,
                              key: ValueKey(
                                'settings_video_buffer_${profile.name}',
                              ),
                            ),
                          ),
                      ],
                      selected: {prefs.bufferProfile},
                      onSelectionChanged: (sel) =>
                          update(prefs.copyWith(bufferProfile: sel.first)),
                    ),
                  ),
                ],
              ),
            ),
            const Divider(height: 1, indent: 16, endIndent: 16),
            SwitchListTile(
              key: const ValueKey('settings_video_preload_next_switch'),
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 16,
                vertical: 2,
              ),
              secondary: const Icon(Icons.bolt_rounded),
              title: const Text('自动预解析下一集'),
              subtitle: const Text('临近尾声时静默预解同线路下一集流地址，切集更快'),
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
        _SettingsCard(
          children: [
            Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('默认阅读模式', style: theme.textTheme.titleSmall),
                  const SizedBox(height: 4),
                  Text(
                    '与漫画阅读器内抽屉设置实时双向同步',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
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
            if (readingMode != ComicReadingMode.webtoon) ...[
              const Divider(height: 1, indent: 16, endIndent: 16),
              Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('单页翻页方向', style: theme.textTheme.titleSmall),
                    const SizedBox(height: 10),
                    SizedBox(
                      width: double.infinity,
                      child: SegmentedButton<ComicReadingDirection>(
                        key: const ValueKey(
                          'settings_comic_direction_segmented',
                        ),
                        showSelectedIcon: false,
                        segments: const [
                          ButtonSegment(
                            value: ComicReadingDirection.ltr,
                            label: Text('从左到右'),
                          ),
                          ButtonSegment(
                            value: ComicReadingDirection.rtl,
                            label: Text('从右到左'),
                          ),
                        ],
                        selected: {direction},
                        onSelectionChanged: (sel) => setDirection(sel.first),
                      ),
                    ),
                  ],
                ),
              ),
            ],
            const Divider(height: 1, indent: 16, endIndent: 16),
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
            const Divider(height: 1, indent: 16, endIndent: 16),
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
                              border: Border.all(color: colorScheme.outline),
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
            const Divider(height: 1, indent: 16, endIndent: 16),
            SwitchListTile(
              key: const ValueKey('settings_comic_single_cover_switch'),
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 16,
                vertical: 2,
              ),
              secondary: const Icon(Icons.menu_book_outlined),
              title: const Text('双页封面单页偏移'),
              subtitle: const Text('首页单独展示，避免跨页分镜错位'),
              value: prefs.singleCover,
              onChanged: (v) => widget.onComicPreferencesChanged(
                prefs.copyWith(singleCover: v),
              ),
            ),
            const Divider(height: 1, indent: 16, endIndent: 16),
            SwitchListTile(
              key: const ValueKey('settings_corner_badge_switch'),
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 16,
                vertical: 2,
              ),
              secondary: const Icon(Icons.pin_outlined),
              title: const Text('显示角落页码微标'),
              subtitle: const Text('收起 HUD 时在角落保留轻淡页码'),
              value: prefs.showCornerPageBadge,
              onChanged: (v) => widget.onComicPreferencesChanged(
                prefs.copyWith(showCornerPageBadge: v),
              ),
            ),
            const Divider(height: 1, indent: 16, endIndent: 16),
            Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('向后预加载页数', style: theme.textTheme.titleSmall),
                  const SizedBox(height: 4),
                  Text(
                    '翻页时提前在后台下载后续页图，与阅读器内设置双向实时同步',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 12),
                  SizedBox(
                    width: double.infinity,
                    child: SegmentedButton<int>(
                      key: const ValueKey(
                        'settings_comic_preload_ahead_segmented',
                      ),
                      showSelectedIcon: false,
                      segments: [
                        for (final count
                            in ComicPreferences.supportedPreloadAheadPages)
                          ButtonSegment<int>(
                            value: count,
                            label: Text(
                              '$count 页',
                              key: ValueKey('settings_comic_preload_$count'),
                            ),
                          ),
                      ],
                      selected: {prefs.preloadAheadPages},
                      onSelectionChanged: (sel) =>
                          widget.onComicPreferencesChanged(
                        prefs.copyWith(preloadAheadPages: sel.first),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const Divider(height: 1, indent: 16, endIndent: 16),
            SwitchListTile(
              key: const ValueKey('settings_comic_prefetch_next_switch'),
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 16,
                vertical: 2,
              ),
              secondary: const Icon(Icons.fast_forward_rounded),
              title: const Text('自动预取下一话'),
              subtitle: const Text('读至当前话末页附近时后台预热下一话前几页'),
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
    final roomPrefs = widget.roomPreferences.value;

    return _SettingsCard(
      children: [
        ListTile(
          key: const ValueKey('settings_server_url_tile'),
          onTap: widget.onOpenSyncConnectionDialog,
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 16,
            vertical: 6,
          ),
          leading: const Icon(Icons.dns_outlined),
          title: const Text('中转服务器地址'),
          subtitle: Text(
            widget.effectiveServerUrl.trim().isEmpty
                ? '未配置（支持 HTTP/HTTPS 与 /cadence 子路径）'
                : widget.effectiveServerUrl,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          trailing: const Icon(Icons.chevron_right_rounded),
        ),
        const Divider(height: 1, indent: 16, endIndent: 16),
        ListTile(
          key: const ValueKey('settings_nickname_tile'),
          onTap: widget.onOpenSyncConnectionDialog,
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 16,
            vertical: 6,
          ),
          leading: const Icon(Icons.person_outline_rounded),
          title: const Text('默认昵称'),
          subtitle: Text(widget.effectiveNickname),
          trailing: const Icon(Icons.chevron_right_rounded),
        ),
        const Divider(height: 1, indent: 16, endIndent: 16),
        SwitchListTile(
          key: const ValueKey('settings_duo_effects_switch'),
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 16,
            vertical: 4,
          ),
          secondary: const Icon(Icons.favorite_border_rounded),
          title: const Text('情侣房亲密互动动效'),
          subtitle: const Text('开启后展示柔光飘浮反应与动效；关闭后仅保留极简文字提示'),
          value: roomPrefs.duoIntimateEffectsEnabled,
          onChanged: (v) => unawaited(
            widget.roomPreferences.update(
              roomPrefs.copyWith(duoIntimateEffectsEnabled: v),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildAboutDataPanel(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final tokens = context.cadence;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _SettingsCard(
          children: [
            ListTile(
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 16,
                vertical: 6,
              ),
              leading: Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: colorScheme.primary,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(
                  Icons.play_arrow_rounded,
                  color: colorScheme.onPrimary,
                  size: 20,
                ),
              ),
              title: const Text('Cadence'),
              subtitle: const Text('跨端同步影音与漫画播放器'),
              trailing: Text(
                'v0.3',
                style: CadenceTypography.tabular(
                  theme.textTheme.labelMedium ?? const TextStyle(),
                ),
              ),
            ),
            const Divider(height: 1, indent: 16, endIndent: 16),
            ListTile(
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 16,
                vertical: 2,
              ),
              title: const Text('设备标识'),
              trailing: Text(
                widget.deviceId,
                style: CadenceTypography.tabular(
                  theme.textTheme.bodySmall ??
                      CadenceTypography.labelCaption(tokens),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        _SettingsCard(
          children: [
            ListTile(
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 16,
                vertical: 4,
              ),
              leading: const Icon(Icons.storage_outlined),
              title: const Text('本地记录概览'),
              subtitle: Text(
                '独看记录 ${widget.soloHistoryCount} 条 · 漫画书架 ${widget.comicShelfCount} 部 · 已存房间 ${widget.savedRoomsCount} 个',
                style: CadenceTypography.tabular(
                  theme.textTheme.bodySmall ?? const TextStyle(),
                ),
              ),
            ),
            if (widget.onClearSavedRooms != null) ...[
              const Divider(height: 1, indent: 16, endIndent: 16),
              ListTile(
                key: const ValueKey('settings_clear_rooms_btn'),
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 4,
                ),
                leading: Icon(
                  Icons.delete_outline_rounded,
                  color: colorScheme.error,
                ),
                title: Text(
                  '清空本机已保存房间列表',
                  style: TextStyle(color: colorScheme.error),
                ),
                subtitle: const Text('仅移除本机凭证与缓存记录，不影响服务端状态'),
                onTap: () => unawaited(_confirmClearRooms(context)),
              ),
            ],
          ],
        ),
        const SizedBox(height: 16),
        _SettingsCard(
          children: const [
            ListTile(
              contentPadding: EdgeInsets.symmetric(horizontal: 16, vertical: 6),
              leading: Icon(Icons.code_rounded),
              title: Text('开源致谢'),
              subtitle: Text('基于 Flutter Material 3、media_kit、QuickJS 与 Go 构建'),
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
    return Material(
      color: selected ? colorScheme.primaryContainer : Colors.transparent,
      borderRadius: BorderRadius.circular(14),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
          child: Row(
            children: [
              Icon(
                category.icon,
                size: 20,
                color: selected
                    ? colorScheme.onPrimaryContainer
                    : colorScheme.onSurfaceVariant,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      category.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelLarge?.copyWith(
                        color: selected
                            ? colorScheme.onPrimaryContainer
                            : colorScheme.onSurface,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: selected
                            ? colorScheme.onPrimaryContainer.withValues(
                                alpha: 0.78,
                              )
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

class _SettingsCard extends StatelessWidget {
  final List<Widget> children;

  const _SettingsCard({required this.children});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Theme.of(context).colorScheme.surfaceContainerLow,
      borderRadius: BorderRadius.circular(16),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: children,
      ),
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
          appBar: AppBar(title: Text(category.title)),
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
                  padding: EdgeInsets.fromLTRB(16, 12, 16, 28 + extraBottom),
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
