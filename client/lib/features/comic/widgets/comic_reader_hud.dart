import '../../../core/protocol/ws_models.dart';
import '../../../theme/cadence_theme.dart';
import '../../../theme/material_compat.dart';
import '../comic_reader_adapter.dart';
import '../comic_ui_models.dart';

enum ComicReaderDrawerKind { none, chapters, settings, space }

/// Unified top SafeArea vertical flow (`Column`) housing the reader top HUD
/// toolbar and all stacked status banners (reconnect pill, Duo poke toast,
/// room chapter-switch notice).
///
/// Strictly avoids fixed pixel top offsets so wrapped narrow-screen toolbars
/// NEVER overlap notices below them.
class ComicReaderTopHudColumn extends StatelessWidget {
  final ComicReaderAdapter adapter;
  final bool hudVisible;
  final bool pinPlacementActive;
  final VoidCallback onBack;
  final VoidCallback onTogglePinPlacement;
  final VoidCallback onOpenChapters;
  final VoidCallback onOpenSettings;
  final VoidCallback onOpenSpace;

  const ComicReaderTopHudColumn({
    super.key,
    required this.adapter,
    required this.hudVisible,
    required this.pinPlacementActive,
    required this.onBack,
    required this.onTogglePinPlacement,
    required this.onOpenChapters,
    required this.onOpenSettings,
    required this.onOpenSpace,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final tokens = context.cadence;
    final palette = tokens.modePalette;
    final sync = adapter.syncState;
    final isDark = theme.brightness == Brightness.dark;
    final hudBg = isDark
        ? const Color(0xEB171A21)
        : const Color(0xEBFFFFFF);

    return SafeArea(
      bottom: false,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AnimatedSlide(
            offset: hudVisible ? Offset.zero : const Offset(0, -1.05),
            duration: CadenceTokens.modeTransitionDuration,
            curve: CadenceTokens.modeTransitionCurve,
            child: AnimatedOpacity(
              key: const ValueKey('comic_reader_top_hud_opacity'),
              opacity: hudVisible ? 1.0 : 0.0,
              duration: CadenceTokens.modeTransitionDuration,
              child: IgnorePointer(
                ignoring: !hudVisible,
                child: Container(
                  key: const ValueKey('comic_reader_top_hud'),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: hudBg,
                    border: Border(
                      bottom: BorderSide(color: colorScheme.outlineVariant),
                    ),
                  ),
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final isCompact = constraints.maxWidth < 680;
                      return Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                            children: [
                              IconButton(
                                key: const ValueKey('comic_reader_back_btn'),
                                tooltip: '返回',
                                constraints: const BoxConstraints(
                                  minWidth: 48,
                                  minHeight: 48,
                                ),
                                onPressed: onBack,
                                icon: const Icon(Icons.arrow_back_rounded),
                              ),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      adapter.comic.title,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: theme.textTheme.titleSmall,
                                    ),
                                    Text(
                                      adapter.currentChapter.title,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: theme.textTheme.labelSmall,
                                    ),
                                  ],
                                ),
                              ),
                              if (!isCompact) ...[
                                const SizedBox(width: 8),
                                _buildModeStrip(context, palette, sync),
                              ],
                              const SizedBox(width: 4),
                              if (sync.isSolo)
                                FilledButton.tonalIcon(
                                  key: const ValueKey(
                                    'comic_reader_promote_btn',
                                  ),
                                  onPressed: onOpenSpace,
                                  icon: const Icon(
                                    Icons.group_add_outlined,
                                    size: 17,
                                  ),
                                  label: Text(isCompact ? '同看' : '邀请一起看'),
                                )
                              else
                                OutlinedButton.icon(
                                  key: const ValueKey(
                                    'comic_reader_space_btn',
                                  ),
                                  onPressed: onOpenSpace,
                                  style: OutlinedButton.styleFrom(
                                    side: BorderSide(
                                      color: palette.accentBorder,
                                    ),
                                  ),
                                  icon: Icon(
                                    sync.isDuo
                                        ? Icons.lock_outline_rounded
                                        : Icons.groups_outlined,
                                    size: 16,
                                    color: palette.accent,
                                  ),
                                  label: Text(
                                    sync.isDuo ? '2/2' : '${sync.members.length} 人',
                                    style: CadenceTypography.tabular(
                                      TextStyle(color: palette.accent),
                                    ),
                                  ),
                                ),
                              IconButton(
                                key: const ValueKey(
                                  'comic_reader_chapters_btn',
                                ),
                                tooltip: '目录',
                                constraints: const BoxConstraints(
                                  minWidth: 48,
                                  minHeight: 48,
                                ),
                                onPressed: onOpenChapters,
                                icon: const Icon(Icons.list_rounded),
                              ),
                              IconButton(
                                key: const ValueKey(
                                  'comic_reader_settings_btn',
                                ),
                                tooltip: '阅读设置',
                                constraints: const BoxConstraints(
                                  minWidth: 48,
                                  minHeight: 48,
                                ),
                                onPressed: onOpenSettings,
                                icon: const Icon(Icons.tune_rounded),
                              ),
                            ],
                          ),
                          if (isCompact && !sync.isSolo) ...[
                            const SizedBox(height: 6),
                            SingleChildScrollView(
                              scrollDirection: Axis.horizontal,
                              child: _buildModeStrip(context, palette, sync),
                            ),
                          ],
                        ],
                      );
                    },
                  ),
                ),
              ),
            ),
          ),
          if (sync.reconnectStatus != null &&
              sync.reconnectStatus!.trim().isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
              child: Center(
                child: Container(
                  key: const ValueKey('comic_reader_reconnect_pill'),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: colorScheme.surfaceContainerHigh,
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(
                      color: tokens.semanticWarning.withValues(alpha: 0.45),
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.sync_problem_rounded,
                        size: 15,
                        color: tokens.semanticWarning,
                      ),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          sync.reconnectStatus!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelMedium?.copyWith(
                            color: colorScheme.onSurface,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          if (adapter.pokeNotice != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
              child: Center(
                child: Container(
                  key: const ValueKey('comic_reader_poke_toast'),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 7,
                  ),
                  decoration: BoxDecoration(
                    color: colorScheme.tertiaryContainer,
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(
                      color: colorScheme.tertiary.withValues(alpha: 0.35),
                    ),
                  ),
                  child: Text(
                    adapter.pokeNotice!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: colorScheme.onTertiaryContainer,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
            ),
          if (sync.chapterSwitchNotice != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
              child: Center(
                child: Container(
                  key: const ValueKey('comic_reader_chapter_switch_banner'),
                  padding: const EdgeInsets.fromLTRB(14, 6, 8, 6),
                  decoration: BoxDecoration(
                    color: colorScheme.surfaceContainerLow,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: palette.accentBorder),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.10),
                        blurRadius: 12,
                        offset: const Offset(0, 3),
                      ),
                    ],
                  ),
                  child: Wrap(
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 10,
                    runSpacing: 4,
                    children: [
                      Text(
                        '房间已切换至 ${sync.chapterSwitchNotice!.newChapterTitle}',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colorScheme.onSurface,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      TextButton(
                        key: const ValueKey('comic_stay_old_chapter_btn'),
                        onPressed: adapter.stayOnPreviousChapterSolo,
                        child: Text(
                          '留在${sync.chapterSwitchNotice!.previousChapterTitle}独看',
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          if (pinPlacementActive)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
              child: Center(
                child: Container(
                  key: const ValueKey('comic_pin_mode_hint'),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: palette.accentSurface,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        '轻点漫画分镜放置气泡',
                        style: theme.textTheme.labelMedium?.copyWith(
                          color: palette.onAccentSurface,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(width: 8),
                      InkWell(
                        onTap: onTogglePinPlacement,
                        child: Icon(
                          Icons.close_rounded,
                          size: 16,
                          color: palette.onAccentSurface,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildModeStrip(
    BuildContext context,
    CadenceModePalette palette,
    ComicSyncSnapshot sync,
  ) {
    final theme = Theme.of(context);
    if (sync.isSolo) {
      return const SizedBox.shrink();
    }

    final partner = sync.partnerMember;
    final leader = sync.leaderMember;

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (sync.isDuo && partner != null)
          InkWell(
            key: const ValueKey('comic_duo_partner_pill'),
            borderRadius: BorderRadius.circular(999),
            onTap: () => adapter.jumpToMember(partner),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: palette.accentSurface,
                borderRadius: BorderRadius.circular(999),
                border: Border.all(color: palette.accentBorder),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 7,
                    height: 7,
                    decoration: BoxDecoration(
                      color: palette.accent,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    sync.followMode == ComicFollowMode.viewportFollow
                        ? '${partner.nickname} · 视口跟随 · 第 ${partner.pageIndex + 1} 页'
                        : '${partner.nickname} · 第 ${partner.pageIndex + 1} 页',
                    style: CadenceTypography.tabular(
                      (theme.textTheme.labelSmall ?? const TextStyle())
                          .copyWith(
                        color: palette.onAccentSurface,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          )
        else if (sync.isParty)
          Container(
            key: const ValueKey('comic_party_leader_pill'),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color: palette.accentSurface,
              borderRadius: BorderRadius.circular(999),
              border: Border.all(color: palette.accentBorder),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.auto_awesome_rounded,
                  size: 13,
                  color: palette.onAccentSurface,
                ),
                const SizedBox(width: 5),
                Text(
                  leader != null
                      ? '领读：${leader.nickname} · 第 ${leader.pageIndex + 1} 页'
                      : sync.followMode.labelFor(sync.mode),
                  style: CadenceTypography.tabular(
                    (theme.textTheme.labelSmall ?? const TextStyle()).copyWith(
                      color: palette.onAccentSurface,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
          ),
        const SizedBox(width: 6),
        ActionChip(
          key: const ValueKey('comic_follow_mode_toggle_chip'),
          visualDensity: VisualDensity.compact,
          label: Text(sync.followMode.labelFor(sync.mode)),
          onPressed: () {
            final next = sync.followMode == ComicFollowMode.viewportFollow
                ? ComicFollowMode.freeRead
                : ComicFollowMode.viewportFollow;
            adapter.requestFollowMode(next);
          },
        ),
        const SizedBox(width: 4),
        if (sync.isDuo)
          ActionChip(
            key: const ValueKey('comic_duo_poke_btn'),
            visualDensity: VisualDensity.compact,
            avatar: const Icon(Icons.touch_app_outlined, size: 15),
            label: Text(
              adapter.pokeCooldownSeconds > 0
                  ? '戳一戳 (${adapter.pokeCooldownSeconds}s)'
                  : '戳一戳',
            ),
            onPressed:
                adapter.pokeCooldownSeconds > 0 ? null : adapter.sendDuoPoke,
          ),
        const SizedBox(width: 4),
        ActionChip(
          key: const ValueKey('comic_pin_place_btn'),
          visualDensity: VisualDensity.compact,
          avatar: Icon(
            pinPlacementActive
                ? Icons.push_pin_rounded
                : Icons.add_comment_outlined,
            size: 15,
          ),
          label: const Text('贴气泡'),
          onPressed: onTogglePinPlacement,
        ),
        const SizedBox(width: 4),
        ActionChip(
          key: const ValueKey('comic_bubble_filter_btn'),
          visualDensity: VisualDensity.compact,
          label: Text(adapter.bubbleFilter.label),
          onPressed: adapter.cycleBubbleFilter,
        ),
      ],
    );
  }
}

/// Bottom reader bar strictly clearing Android 48dp 3-button nav bars via
/// `SafeArea(top: false)` + `cadenceExtraBottomClearance(context)`.
class ComicReaderBottomBar extends StatelessWidget {
  final ComicReaderAdapter adapter;
  final bool hudVisible;
  final ValueChanged<int> onSeekPage;
  final VoidCallback onPreviousChapter;
  final VoidCallback onNextChapter;
  final VoidCallback onOpenChapters;
  final VoidCallback onCycleReadingMode;
  final VoidCallback onOpenSettings;

  const ComicReaderBottomBar({
    super.key,
    required this.adapter,
    required this.hudVisible,
    required this.onSeekPage,
    required this.onPreviousChapter,
    required this.onNextChapter,
    required this.onOpenChapters,
    required this.onCycleReadingMode,
    required this.onOpenSettings,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final tokens = context.cadence;
    final sync = adapter.syncState;
    final total = adapter.pages.length;
    final current = adapter.currentPageIndex;
    final extraBottom = cadenceExtraBottomClearance(context);
    final isDark = theme.brightness == Brightness.dark;
    final hudBg = isDark ? const Color(0xEB171A21) : const Color(0xEBFFFFFF);

    final showReturnToLeader = !sync.isSolo &&
        (sync.isDetached ||
            (sync.followMode == ComicFollowMode.freeRead &&
                sync.leaderMember != null &&
                sync.leaderMember!.pageIndex != current));
    final leaderName =
        sync.leaderMember?.nickname ?? sync.partnerMember?.nickname ?? '领读者';
    final leaderPage =
        (sync.leaderMember?.pageIndex ?? sync.anchorPageIndex) + 1;

    return SafeArea(
      top: false,
      child: Padding(
        padding: EdgeInsets.only(bottom: extraBottom),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (showReturnToLeader)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: FilledButton.tonalIcon(
                  key: const ValueKey('comic_return_to_leader_btn'),
                  onPressed: adapter.returnToLeader,
                  style: FilledButton.styleFrom(
                    backgroundColor: colorScheme.surfaceContainerHigh,
                    foregroundColor: colorScheme.onSurface,
                    side: BorderSide(
                      color: tokens.semanticWarning.withValues(alpha: 0.55),
                    ),
                  ),
                  icon: Icon(
                    Icons.my_location_rounded,
                    size: 16,
                    color: tokens.semanticWarning,
                  ),
                  label: Text(
                    sync.isDetached
                        ? '已暂离领读 · 回到$leaderName第 $leaderPage 页'
                        : '回到$leaderName所在页（第 $leaderPage 页）',
                  ),
                ),
              )
            else if (adapter.returnOriginPageIndex != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: FilledButton.tonalIcon(
                  key: const ValueKey('comic_return_origin_btn'),
                  onPressed: adapter.returnToOriginPage,
                  icon: const Icon(Icons.undo_rounded, size: 16),
                  label: Text(
                    '返回我刚才的第 ${adapter.returnOriginPageIndex! + 1} 页',
                  ),
                ),
              ),
            AnimatedSlide(
              offset: hudVisible ? Offset.zero : const Offset(0, 1.15),
              duration: CadenceTokens.modeTransitionDuration,
              curve: CadenceTokens.modeTransitionCurve,
              child: AnimatedOpacity(
                opacity: hudVisible ? 1.0 : 0.0,
                duration: CadenceTokens.modeTransitionDuration,
                child: IgnorePointer(
                  ignoring: !hudVisible,
                  child: Container(
                    key: const ValueKey('comic_reader_bottom_bar'),
                    padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
                    decoration: BoxDecoration(
                      color: hudBg,
                      border: Border(
                        top: BorderSide(color: colorScheme.outlineVariant),
                      ),
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (total > 1)
                          SizedBox(
                            height: 36,
                            child: Row(
                              children: [
                                Text(
                                  adapter.direction ==
                                              ComicReadingDirection.rtl &&
                                          adapter.readingMode !=
                                              ComicReadingMode.webtoon
                                      ? '$total'
                                      : '${current + 1}',
                                  style: CadenceTypography.tabular(
                                    theme.textTheme.labelSmall ??
                                        const TextStyle(),
                                  ),
                                ),
                                Expanded(
                                  child: Directionality(
                                    textDirection: adapter.direction ==
                                                ComicReadingDirection.rtl &&
                                            adapter.readingMode !=
                                                ComicReadingMode.webtoon
                                        ? TextDirection.rtl
                                        : TextDirection.ltr,
                                    child: Slider(
                                      key: const ValueKey(
                                        'comic_reader_page_slider',
                                      ),
                                      min: 0,
                                      max: (total - 1).toDouble(),
                                      divisions: total - 1,
                                      value: current
                                          .clamp(0, total - 1)
                                          .toDouble(),
                                      onChanged: (v) => onSeekPage(v.round()),
                                    ),
                                  ),
                                ),
                                Text(
                                  adapter.direction ==
                                              ComicReadingDirection.rtl &&
                                          adapter.readingMode !=
                                              ComicReadingMode.webtoon
                                      ? '${current + 1}'
                                      : '$total',
                                  style: CadenceTypography.tabular(
                                    theme.textTheme.labelSmall ??
                                        const TextStyle(),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceAround,
                          children: [
                            _BottomActionItem(
                              buttonKey: const ValueKey('comic_prev_chapter_btn'),
                              icon: Icons.skip_previous_rounded,
                              label: '上一话',
                              onTap: adapter.previousChapter == null
                                  ? null
                                  : onPreviousChapter,
                            ),
                            _BottomActionItem(
                              buttonKey: const ValueKey('comic_bottom_chapters_btn'),
                              icon: Icons.menu_book_outlined,
                              label: '目录',
                              onTap: onOpenChapters,
                            ),
                            _BottomActionItem(
                              buttonKey: const ValueKey('comic_mode_cycle_btn'),
                              icon: Icons.chrome_reader_mode_outlined,
                              label: adapter.readingMode.label,
                              onTap: onCycleReadingMode,
                            ),
                            _BottomActionItem(
                              buttonKey: const ValueKey('comic_bottom_settings_btn'),
                              icon: Icons.tune_rounded,
                              label: '设置',
                              onTap: onOpenSettings,
                            ),
                            _BottomActionItem(
                              buttonKey: const ValueKey('comic_next_chapter_btn'),
                              icon: Icons.skip_next_rounded,
                              label: '下一话',
                              onTap: adapter.nextChapter == null
                                  ? null
                                  : onNextChapter,
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _BottomActionItem extends StatelessWidget {
  final Key buttonKey;
  final IconData icon;
  final String label;
  final VoidCallback? onTap;

  const _BottomActionItem({
    required this.buttonKey,
    required this.icon,
    required this.label,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final enabled = onTap != null;
    final fg = enabled
        ? colorScheme.onSurface
        : colorScheme.onSurfaceVariant.withValues(alpha: 0.4);

    return InkWell(
      key: buttonKey,
      borderRadius: BorderRadius.circular(10),
      onTap: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minWidth: 52, minHeight: 48),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 20, color: fg),
              const SizedBox(height: 2),
              Text(
                label,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: fg,
                  fontSize: 11,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Right-edge Party Room member avatar page rail.
class ComicPartyAvatarRail extends StatefulWidget {
  final ComicReaderAdapter adapter;
  final ValueChanged<ComicMemberPosition> onJumpToMember;

  const ComicPartyAvatarRail({
    super.key,
    required this.adapter,
    required this.onJumpToMember,
  });

  @override
  State<ComicPartyAvatarRail> createState() => _ComicPartyAvatarRailState();
}

class _ComicPartyAvatarRailState extends State<ComicPartyAvatarRail> {
  ComicMemberPosition? _selectedMember;

  @override
  Widget build(BuildContext context) {
    final sync = widget.adapter.syncState;
    if (!sync.isParty || sync.members.isEmpty) return const SizedBox.shrink();

    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final total = widget.adapter.pages.length;
    final grouped = <int, List<ComicMemberPosition>>{};
    for (final m in sync.members) {
      if (!m.isOnline) continue;
      final page = total > 0 ? m.pageIndex.clamp(0, total - 1) : 0;
      grouped.putIfAbsent(page, () => []).add(m);
    }

    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        if (_selectedMember != null)
          Container(
            key: const ValueKey('comic_party_member_popover'),
            width: 210,
            margin: const EdgeInsets.only(right: 8),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: colorScheme.surfaceContainerLow,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: colorScheme.outlineVariant),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.16),
                  blurRadius: 16,
                  offset: const Offset(0, 4),
                ),
              ],
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        '${_selectedMember!.nickname}${_selectedMember!.deviceId == sync.leaderId ? ' · 领读' : (_selectedMember!.isHost ? ' · 房主' : '')}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelLarge,
                      ),
                    ),
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      constraints: const BoxConstraints(
                        minWidth: 32,
                        minHeight: 32,
                      ),
                      onPressed: () => setState(() => _selectedMember = null),
                      icon: const Icon(Icons.close_rounded, size: 15),
                    ),
                  ],
                ),
                Text(
                  '正在看第 ${_selectedMember!.pageIndex + 1} 页',
                  style: CadenceTypography.tabular(
                    theme.textTheme.bodySmall ?? const TextStyle(),
                  ),
                ),
                if (_selectedMember!.latestComment != null &&
                    _selectedMember!.latestComment!.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Text(
                    '“${_selectedMember!.latestComment!}”',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colorScheme.onSurface,
                    ),
                  ),
                ],
                const SizedBox(height: 10),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.tonal(
                    key: const ValueKey('comic_jump_member_btn'),
                    onPressed: () {
                      final target = _selectedMember!;
                      setState(() => _selectedMember = null);
                      widget.onJumpToMember(target);
                    },
                    child: Text('去第 ${_selectedMember!.pageIndex + 1} 页看看'),
                  ),
                ),
              ],
            ),
          ),
        Container(
          key: const ValueKey('comic_party_avatar_rail'),
          width: 40,
          padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
          decoration: BoxDecoration(
            color: colorScheme.surfaceContainerLow.withValues(alpha: 0.88),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: colorScheme.outlineVariant),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final entry in grouped.entries.toList()
                ..sort((a, b) => a.key.compareTo(b.key)))
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: _buildAvatarNode(
                    context,
                    entry.value,
                    sync.leaderId,
                    sync.myDeviceId,
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildAvatarNode(
    BuildContext context,
    List<ComicMemberPosition> group,
    String leaderId,
    String myDeviceId,
  ) {
    final lead = group.first;
    final isLeader = group.any((m) => m.deviceId == leaderId);
    final isMe = group.any((m) => m.deviceId == myDeviceId);
    final color = CadenceTypography.memberColorFor(lead.colorHex);
    final initial = lead.nickname.isNotEmpty ? lead.nickname.substring(0, 1) : '?';

    return Tooltip(
      message: '${lead.nickname} · 第 ${lead.pageIndex + 1} 页',
      child: GestureDetector(
        key: ValueKey('comic_rail_member_${lead.deviceId}'),
        onTap: () => setState(() => _selectedMember = lead),
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Container(
              width: 28,
              height: 28,
              decoration: BoxDecoration(
                color: color,
                shape: BoxShape.circle,
                border: Border.all(
                  color: isMe
                      ? Theme.of(context).colorScheme.primary
                      : Colors.white,
                  width: isMe ? 2.2 : 1.5,
                ),
              ),
              alignment: Alignment.center,
              child: Text(
                initial,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            if (isLeader)
              Positioned(
                right: -2,
                top: -2,
                child: Container(
                  width: 11,
                  height: 11,
                  decoration: BoxDecoration(
                    color: Theme.of(context).colorScheme.secondary,
                    shape: BoxShape.circle,
                    border: Border.all(color: Colors.white, width: 1.2),
                  ),
                ),
              ),
            if (group.length > 1)
              Positioned(
                right: -4,
                bottom: -3,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 3),
                  decoration: BoxDecoration(
                    color: Theme.of(context).colorScheme.onSurface,
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    '×${group.length}',
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.surface,
                      fontSize: 9,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Shared panel content for Desktop non-blocking right drawer (`320dp`) and
/// Mobile `ModalBottomSheet` (`SafeArea(top: false)` + `cadenceExtraBottomClearance`).
class ComicReaderDrawerContent extends StatelessWidget {
  final ComicReaderDrawerKind kind;
  final ComicReaderAdapter adapter;
  final bool isSideDrawer;
  final bool isWideViewport;
  final String serverBaseUrl;
  final String nickname;
  final VoidCallback onClose;
  final ValueChanged<ComicChapterItem> onSelectChapter;

  const ComicReaderDrawerContent({
    super.key,
    required this.kind,
    required this.adapter,
    required this.isSideDrawer,
    required this.isWideViewport,
    required this.serverBaseUrl,
    required this.nickname,
    required this.onClose,
    required this.onSelectChapter,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final extraBottom = cadenceExtraBottomClearance(context);
    final title = switch (kind) {
      ComicReaderDrawerKind.chapters => '目录选话',
      ComicReaderDrawerKind.settings => '阅读设置',
      ComicReaderDrawerKind.space =>
        adapter.syncState.isSolo ? '邀请一起看' : '同看空间',
      ComicReaderDrawerKind.none => '',
    };

    return Material(
      key: ValueKey('comic_reader_drawer_${kind.name}'),
      color: colorScheme.surface,
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: isSideDrawer
              ? Border(left: BorderSide(color: colorScheme.outlineVariant))
              : Border(top: BorderSide(color: colorScheme.outlineVariant)),
        ),
        child: SafeArea(
          top: isSideDrawer,
          left: !isSideDrawer,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 10, 8, 8),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(title, style: theme.textTheme.titleMedium),
                    ),
                    IconButton(
                      key: const ValueKey('comic_drawer_close_btn'),
                      tooltip: '关闭',
                      constraints: const BoxConstraints(
                        minWidth: 48,
                        minHeight: 48,
                      ),
                      onPressed: onClose,
                      icon: const Icon(Icons.close_rounded, size: 20),
                    ),
                  ],
                ),
              ),
              const Divider(height: 1),
              Expanded(
                child: SingleChildScrollView(
                  padding: EdgeInsets.fromLTRB(18, 16, 18, 20 + extraBottom),
                  child: switch (kind) {
                    ComicReaderDrawerKind.chapters =>
                      _buildChaptersBody(context),
                    ComicReaderDrawerKind.settings =>
                      _buildSettingsBody(context),
                    ComicReaderDrawerKind.space => _buildSpaceBody(context),
                    ComicReaderDrawerKind.none => const SizedBox.shrink(),
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildChaptersBody(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final chapters = adapter.comic.chapters;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final chapter in chapters) ...[
          Material(
            key: ValueKey('comic_drawer_chapter_${chapter.chapterId}'),
            color: chapter.chapterId == adapter.currentChapter.chapterId
                ? colorScheme.primaryContainer.withValues(alpha: 0.72)
                : colorScheme.surfaceContainerLow,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
              side: BorderSide(
                color: chapter.chapterId == adapter.currentChapter.chapterId
                    ? colorScheme.primary.withValues(alpha: 0.45)
                    : colorScheme.outlineVariant,
              ),
            ),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: () => onSelectChapter(chapter),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 12,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      chapter.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: chapter.chapterId ==
                                adapter.currentChapter.chapterId
                            ? colorScheme.onPrimaryContainer
                            : adapter.comic.isChapterRead(chapter.chapterId)
                                ? colorScheme.onSurfaceVariant
                                : colorScheme.onSurface,
                        fontWeight: chapter.chapterId ==
                                adapter.currentChapter.chapterId
                            ? FontWeight.w600
                            : FontWeight.w500,
                      ),
                    ),
                    if (chapter.formattedUpdatedAt != null ||
                        chapter.pageCount != null) ...[
                      const SizedBox(height: 3),
                      Text(
                        [
                          if (chapter.formattedUpdatedAt != null)
                            chapter.formattedUpdatedAt!,
                          if (chapter.pageCount != null)
                            '${chapter.pageCount} 页',
                          if (adapter.comic.isChapterRead(chapter.chapterId))
                            '已读',
                        ].join(' · '),
                        style: CadenceTypography.tabular(
                          theme.textTheme.labelSmall ?? const TextStyle(),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 8),
        ],
      ],
    );
  }

  Widget _buildSettingsBody(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('阅读方式', style: theme.textTheme.titleSmall),
        const SizedBox(height: 10),
        SizedBox(
          width: double.infinity,
          child: SegmentedButton<ComicReadingMode>(
            key: const ValueKey('comic_settings_mode_segmented'),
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
            selected: {adapter.readingMode},
            onSelectionChanged: (sel) => adapter.setReadingMode(sel.first),
          ),
        ),
        if (adapter.readingMode == ComicReadingMode.doublePage &&
            !isWideViewport) ...[
          const SizedBox(height: 8),
          Text(
            '当前为窄屏视口，已自动适配为单页展示；横屏或宽屏下将自动对开双页。',
            style: theme.textTheme.bodySmall,
          ),
        ],
        if (adapter.readingMode != ComicReadingMode.webtoon) ...[
          const SizedBox(height: 20),
          Text('翻页方向', style: theme.textTheme.titleSmall),
          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            child: SegmentedButton<ComicReadingDirection>(
              key: const ValueKey('comic_settings_dir_segmented'),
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
              selected: {adapter.direction},
              onSelectionChanged: (sel) => adapter.setDirection(sel.first),
            ),
          ),
          if (adapter.readingMode == ComicReadingMode.doublePage) ...[
            const SizedBox(height: 8),
            SwitchListTile(
              key: const ValueKey('comic_settings_cover_single_switch'),
              contentPadding: EdgeInsets.zero,
              title: const Text('封面单页偏移'),
              subtitle: const Text('首页单独显示，防止跨页分镜错位'),
              value: adapter.coverSinglePage,
              onChanged: adapter.setCoverSinglePage,
            ),
          ],
        ],
        const SizedBox(height: 20),
        Text('画布纸色', style: theme.textTheme.titleSmall),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final paper in ComicPaperTheme.values)
              ChoiceChip(
                key: ValueKey('comic_paper_${paper.name}'),
                selected: adapter.paperTheme == paper,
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
                onSelected: (_) => adapter.setPaperTheme(paper),
              ),
          ],
        ),
        const SizedBox(height: 20),
        Text('画面比例与显示', style: theme.textTheme.titleSmall),
        const SizedBox(height: 6),
        if (isWideViewport) ...[
          Row(
            children: [
              Text('画布宽度', style: theme.textTheme.bodySmall),
              Expanded(
                child: Slider(
                  min: 0.7,
                  max: 1.25,
                  value: adapter.canvasWidthScale,
                  onChanged: adapter.setCanvasWidthScale,
                ),
              ),
              Text(
                '${(adapter.canvasWidthScale * 100).round()}%',
                style: CadenceTypography.tabular(
                  theme.textTheme.labelSmall ?? const TextStyle(),
                ),
              ),
            ],
          ),
        ],
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('角落常驻微页码'),
          value: adapter.showCornerPageBadge,
          onChanged: adapter.setShowCornerPageBadge,
        ),
      ],
    );
  }

  Widget _buildSpaceBody(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final sync = adapter.syncState;

    if (sync.isSolo) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: colorScheme.surfaceContainer,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Text(
              '当前进度：${adapter.comic.title} · ${adapter.currentChapter.title} · 第 ${adapter.currentPageIndex + 1} 页',
              style: CadenceTypography.tabular(
                theme.textTheme.bodySmall ?? const TextStyle(),
              ),
            ),
          ),
          const SizedBox(height: 16),
          FilledButton.icon(
            key: const ValueKey('comic_promote_duo_btn'),
            onPressed: () async {
              await adapter.promoteToCoRead(
                targetMode: SessionMode.duoPrivate,
                serverUrl: serverBaseUrl,
                nickname: nickname,
                maxMembers: 2,
              );
              onClose();
            },
            icon: const Icon(Icons.favorite_outline_rounded, size: 18),
            label: const Text('热升级为私密双人共读'),
          ),
          const SizedBox(height: 10),
          FilledButton.tonalIcon(
            key: const ValueKey('comic_promote_party_btn'),
            onPressed: () async {
              await adapter.promoteToCoRead(
                targetMode: SessionMode.partyRoom,
                serverUrl: serverBaseUrl,
                nickname: nickname,
                maxMembers: 8,
              );
              onClose();
            },
            icon: const Icon(Icons.groups_outlined, size: 18),
            label: const Text('热升级为好友多人共读'),
          ),
        ],
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: colorScheme.surfaceContainerLow,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: colorScheme.outlineVariant),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                sync.spaceName.isNotEmpty
                    ? sync.spaceName
                    : (sync.isDuo ? '私密双人空间' : '好友共读房'),
                style: theme.textTheme.titleSmall,
              ),
              if (sync.inviteCode != null && sync.inviteCode!.isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(
                  '房间码 ${CadenceTypography.formatRoomCode(sync.inviteCode!)}',
                  style: CadenceTypography.tabular(
                    theme.textTheme.bodyMedium ?? const TextStyle(),
                  ),
                ),
              ],
              const SizedBox(height: 6),
              Text(
                '当前同步方式：${sync.followMode.labelFor(sync.mode)}',
                style: theme.textTheme.bodySmall,
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        SegmentedButton<ComicFollowMode>(
          segments: [
            ButtonSegment(
              value: ComicFollowMode.viewportFollow,
              label: Text(
                ComicFollowMode.viewportFollow.labelFor(sync.mode),
              ),
            ),
            const ButtonSegment(
              value: ComicFollowMode.freeRead,
              label: Text('自由翻页'),
            ),
          ],
          selected: {sync.followMode},
          onSelectionChanged: (sel) => adapter.requestFollowMode(sel.first),
        ),
        const SizedBox(height: 20),
        OutlinedButton.icon(
          key: const ValueKey('comic_detach_solo_btn'),
          onPressed: () {
            adapter.detachToSolo();
            onClose();
          },
          icon: const Icon(Icons.logout_rounded, size: 18),
          label: const Text('退回单人阅读'),
        ),
      ],
    );
  }
}

/// Non-destructive error/missing-plugin/offline overlay rendered on top of the
/// persistent reader canvas.
class ComicReaderErrorOverlay extends StatelessWidget {
  final ComicReaderOverlayError error;
  final VoidCallback onRetry;
  final VoidCallback? onOpenSources;

  const ComicReaderErrorOverlay({
    super.key,
    required this.error,
    required this.onRetry,
    this.onOpenSources,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    final icon = switch (error.kind) {
      ComicOverlayErrorKind.missingPlugin => Icons.extension_off_outlined,
      ComicOverlayErrorKind.offline => Icons.wifi_off_rounded,
      ComicOverlayErrorKind.loadFailed => Icons.broken_image_outlined,
    };

    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 380),
          child: Card(
            key: const ValueKey('comic_reader_error_overlay'),
            margin: EdgeInsets.zero,
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: colorScheme.errorContainer,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Icon(
                      icon,
                      color: colorScheme.onErrorContainer,
                      size: 22,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    error.title,
                    style: theme.textTheme.titleMedium,
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 6),
                  Text(
                    error.message,
                    style: theme.textTheme.bodySmall,
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 16),
                  Wrap(
                    alignment: WrapAlignment.center,
                    spacing: 10,
                    runSpacing: 8,
                    children: [
                      if (error.canRetry)
                        FilledButton(
                          key: const ValueKey('comic_reader_retry_btn'),
                          onPressed: onRetry,
                          child: const Text('重试加载'),
                        ),
                      if (error.canOpenSources && onOpenSources != null)
                        OutlinedButton(
                          key: const ValueKey('comic_reader_open_sources_btn'),
                          onPressed: onOpenSources,
                          child: const Text('前往片源'),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
