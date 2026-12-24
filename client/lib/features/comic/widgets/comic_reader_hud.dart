import 'dart:math' as math;

import '../../../core/comic/comic_models.dart' show ComicPreferences;
import '../../../core/protocol/ws_models.dart';
import '../../../theme/cadence_theme.dart';
import '../../../theme/material_compat.dart';
import '../../rooms/widgets/duo_reaction_widgets.dart';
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
  final bool duoReactionsOpen;
  final FocusNode whisperFocusNode;
  final bool editingWhisper;
  final VoidCallback onBack;
  final VoidCallback onTogglePinPlacement;
  final VoidCallback? onToggleDuoReactions;
  final VoidCallback onOpenChapters;
  final VoidCallback onOpenSettings;
  final VoidCallback onOpenSpace;

  const ComicReaderTopHudColumn({
    super.key,
    required this.adapter,
    required this.hudVisible,
    required this.pinPlacementActive,
    this.duoReactionsOpen = false,
    required this.whisperFocusNode,
    required this.editingWhisper,
    required this.onBack,
    required this.onTogglePinPlacement,
    this.onToggleDuoReactions,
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
    final hudBg = CadenceHudSurface.capsuleFill(colorScheme);
    final isCompactHeight = MediaQuery.sizeOf(context).height < 500;

    final reconnectPill = (sync.reconnectStatus != null &&
            sync.reconnectStatus!.trim().isNotEmpty)
        ? Container(
            key: const ValueKey('comic_reader_reconnect_pill'),
            padding: EdgeInsets.symmetric(
              horizontal: isCompactHeight ? 10 : 12,
              vertical: isCompactHeight ? 4 : 6,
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
                  size: 14,
                  color: tokens.semanticWarning,
                ),
                const SizedBox(width: 5),
                Flexible(
                  child: Text(
                    sync.reconnectStatus!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: colorScheme.onSurface,
                      fontSize: isCompactHeight ? 11.5 : null,
                    ),
                  ),
                ),
              ],
            ),
          )
        : null;

    final pokeToast = adapter.pokeNotice != null
        ? Container(
            key: const ValueKey('comic_reader_poke_toast'),
            padding: EdgeInsets.symmetric(
              horizontal: 12,
              vertical: isCompactHeight ? 4 : 7,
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
          )
        : null;

    final chapterSwitchBanner = sync.chapterSwitchNotice != null
        ? Container(
            key: const ValueKey('comic_reader_chapter_switch_banner'),
            padding: EdgeInsets.fromLTRB(
              12,
              isCompactHeight ? 2 : 6,
              6,
              isCompactHeight ? 2 : 6,
            ),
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
              spacing: 8,
              runSpacing: 2,
              children: [
                Text(
                  '房间已切换至 ${sync.chapterSwitchNotice!.newChapterTitle}',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurface,
                    fontWeight: FontWeight.w500,
                    fontSize: isCompactHeight ? 11.5 : null,
                  ),
                ),
                TextButton(
                  key: const ValueKey('comic_stay_old_chapter_btn'),
                  style: isCompactHeight
                      ? TextButton.styleFrom(
                          minimumSize: const Size(0, 32),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 4,
                          ),
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        )
                      : null,
                  onPressed: adapter.stayOnPreviousChapterSolo,
                  child: Text(
                    '留在${sync.chapterSwitchNotice!.previousChapterTitle}独看',
                  ),
                ),
              ],
            ),
          )
        : null;

    final allOfflineBanner = (!sync.isSolo && sync.pauseReason == 'ALL_OFFLINE')
        ? Container(
            key: const ValueKey('comic_all_offline_pause_pill'),
            padding: EdgeInsets.symmetric(
              horizontal: 12,
              vertical: isCompactHeight ? 4 : 6,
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
                  Icons.pause_circle_outline_rounded,
                  size: 14,
                  color: tokens.semanticWarning,
                ),
                const SizedBox(width: 5),
                Flexible(
                  child: Text(
                    '所有成员离线已自动暂停，等待续播',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: colorScheme.onSurface,
                      fontSize: isCompactHeight ? 11.5 : null,
                    ),
                  ),
                ),
              ],
            ),
          )
        : null;

    final presenterControlHint = (sync.isParty && !sync.canControlRoom)
        ? Container(
            key: const ValueKey('comic_presenter_control_hint'),
            padding: EdgeInsets.symmetric(
              horizontal: 11,
              vertical: isCompactHeight ? 3 : 5,
            ),
            decoration: BoxDecoration(
              color: colorScheme.surfaceContainerHigh.withValues(alpha: 0.92),
              borderRadius: BorderRadius.circular(999),
            ),
            child: Text(
              '由 ${sync.presenterMember?.nickname ?? '主持人'} 主持中 · 翻页仅本地生效',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelSmall?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
            ),
          )
        : null;

    final pinHint = pinPlacementActive
        ? Container(
            key: const ValueKey('comic_pin_mode_hint'),
            padding: EdgeInsets.symmetric(
              horizontal: 12,
              vertical: isCompactHeight ? 4 : 6,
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
          )
        : null;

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
                  padding: EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: isCompactHeight ? 2 : 6,
                  ),
                  decoration: BoxDecoration(
                    color: hudBg,
                    border: Border(
                      bottom: BorderSide(
                        color: CadenceHudSurface.subtleBorder(colorScheme),
                      ),
                    ),
                  ),
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final isCompact = constraints.maxWidth < 900;
                      final inlineModeStrip =
                          !isCompact || (isCompactHeight && constraints.maxWidth >= 600);
                      return Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                            children: [
                              IconButton(
                                key: const ValueKey('comic_reader_back_btn'),
                                tooltip: '返回',
                                constraints: BoxConstraints(
                                  minWidth: isCompactHeight ? 44 : 48,
                                  minHeight: isCompactHeight ? 44 : 48,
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
                                      adapter.comic.chapterDisplayTitle(
                                        adapter.currentChapter,
                                      ),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: theme.textTheme.labelSmall,
                                    ),
                                  ],
                                ),
                              ),
                              if (inlineModeStrip && !sync.isSolo) ...[
                                const SizedBox(width: 8),
                                Flexible(
                                  flex: 2,
                                  child: SingleChildScrollView(
                                    scrollDirection: Axis.horizontal,
                                    child:
                                        _buildModeStrip(context, palette, sync),
                                  ),
                                ),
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
                                    minimumSize: isCompactHeight
                                        ? const Size(44, 36)
                                        : null,
                                    padding: isCompactHeight
                                        ? const EdgeInsets.symmetric(
                                            horizontal: 10,
                                            vertical: 6,
                                          )
                                        : null,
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
                              if (!sync.isSolo &&
                                  adapter.onOpenContentSwitcher != null)
                                IconButton(
                                  key: const ValueKey(
                                    'comic_switch_content_btn',
                                  ),
                                  tooltip: sync.canControlRoom
                                      ? '切换内容'
                                      : '查看内容（由主持人控制）',
                                  constraints: BoxConstraints(
                                    minWidth: isCompactHeight ? 44 : 48,
                                    minHeight: isCompactHeight ? 44 : 48,
                                  ),
                                  onPressed: adapter.onOpenContentSwitcher,
                                  icon: const Icon(Icons.swap_horiz_rounded),
                                ),
                              IconButton(
                                key: const ValueKey(
                                  'comic_reader_chapters_btn',
                                ),
                                tooltip: '目录',
                                constraints: BoxConstraints(
                                  minWidth: isCompactHeight ? 44 : 48,
                                  minHeight: isCompactHeight ? 44 : 48,
                                ),
                                onPressed: onOpenChapters,
                                icon: const Icon(Icons.list_rounded),
                              ),
                              IconButton(
                                key: const ValueKey(
                                  'comic_reader_settings_btn',
                                ),
                                tooltip: '阅读设置',
                                constraints: BoxConstraints(
                                  minWidth: isCompactHeight ? 44 : 48,
                                  minHeight: isCompactHeight ? 44 : 48,
                                ),
                                onPressed: onOpenSettings,
                                icon: const Icon(Icons.tune_rounded),
                              ),
                            ],
                          ),
                          if (!inlineModeStrip && !sync.isSolo) ...[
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
          if (sync.isDuo && duoReactionsOpen)
            Flexible(
              // Give the open bar its natural height until the editor needs to scroll.
              flex: editingWhisper ? 1 : 0,
              child: SingleChildScrollView(
                reverse: true,
                padding: const EdgeInsets.fromLTRB(12, 6, 12, 0),
                child: Align(
                  alignment: Alignment.topRight,
                  heightFactor: 1,
                  child: DuoReactionQuickBar(
                    cinemaStyle: false,
                    whisperFocusNode: whisperFocusNode,
                    onSendReaction: (kind, {text = ''}) {
                      adapter.sendDuoReaction(kind, text: text);
                      if (kind != DuoReactionKind.whisper) {
                        onToggleDuoReactions?.call();
                      }
                    },
                    onClose: onToggleDuoReactions,
                  ),
                ),
              ),
            ),
          if (sync.isDuo && adapter.activeDuoReactions.isNotEmpty)
            Flexible(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 6, 12, 4),
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final events = adapter.activeDuoReactions;
                    final count =
                        (constraints.maxHeight / 60).floor().clamp(1, 3);
                    return Align(
                      alignment: Alignment.topRight,
                      heightFactor: 1,
                      child: SingleChildScrollView(
                        reverse: true,
                        physics: const NeverScrollableScrollPhysics(),
                        child: DuoReactionOverlay(
                          reactions: events.length <= count
                              ? events
                              : events.sublist(events.length - count),
                          effectsEnabled: adapter.duoIntimateEffectsEnabled,
                          cinemaStyle: false,
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
          if (isCompactHeight) ...[
            if (reconnectPill != null ||
                pokeToast != null ||
                allOfflineBanner != null ||
                presenterControlHint != null ||
                chapterSwitchBanner != null ||
                pinHint != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 4, 12, 0),
                child: Wrap(
                  alignment: WrapAlignment.center,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    if (reconnectPill != null) reconnectPill,
                    if (allOfflineBanner != null) allOfflineBanner,
                    if (presenterControlHint != null) presenterControlHint,
                    if (pokeToast != null) pokeToast,
                    if (chapterSwitchBanner != null) chapterSwitchBanner,
                    if (pinHint != null) pinHint,
                  ],
                ),
              ),
          ] else ...[
            if (reconnectPill != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                child: Center(child: reconnectPill),
              ),
            if (allOfflineBanner != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 6, 12, 0),
                child: Center(child: allOfflineBanner),
              ),
            if (presenterControlHint != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 6, 12, 0),
                child: Center(child: presenterControlHint),
              ),
            if (pokeToast != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                child: Center(child: pokeToast),
              ),
            if (chapterSwitchBanner != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                child: Center(child: chapterSwitchBanner),
              ),
            if (pinHint != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                child: Center(child: pinHint),
              ),
          ],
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
                      ? '领读：${leader.nickname} · 第 ${sync.anchorPageIndex + 1} 页'
                      : '等待领读者',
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
        if (sync.isDuo) ...[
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
          if (onToggleDuoReactions != null) ...[
            const SizedBox(width: 4),
            ActionChip(
              key: const ValueKey('comic_duo_reaction_toggle_btn'),
              visualDensity: VisualDensity.compact,
              avatar: Icon(
                duoReactionsOpen
                    ? Icons.favorite_rounded
                    : Icons.favorite_border_rounded,
                size: 15,
              ),
              label: const Text('心意'),
              onPressed: onToggleDuoReactions,
            ),
          ],
        ],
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

/// Mihon-style floating rounded capsule bottom reader dock strictly clearing
/// Android 48dp 3-button nav bars via `SafeArea(top: false)` +
/// `cadenceExtraBottomClearance(context)`.
class ComicReaderBottomBar extends StatelessWidget {
  final ComicReaderAdapter adapter;
  final bool hudVisible;
  final ValueChanged<int> onSeekPage;
  final VoidCallback onPreviousChapter;
  final VoidCallback onNextChapter;
  final VoidCallback onOpenChapters;
  final VoidCallback onCycleReadingMode;
  final VoidCallback onOpenSettings;
  final VoidCallback? onOpenSpace;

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
    this.onOpenSpace,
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
    final hudBg = CadenceHudSurface.capsuleFill(colorScheme);
    final viewportSize = MediaQuery.sizeOf(context);
    final isCompactHeight = viewportSize.height < 500;
    final useSingleRowDock = isCompactHeight && viewportSize.width >= 600;
    final isRtlPaged = adapter.direction == ComicReadingDirection.rtl &&
        adapter.readingMode != ComicReadingMode.webtoon;

    final showReturnToLeader = !sync.isSolo &&
        (sync.isDetached ||
            (sync.followMode == ComicFollowMode.freeRead &&
                sync.leaderMember != null &&
                sync.anchorPageIndex != current));
    final leaderName = sync.leaderMember?.nickname;
    final leaderPage = sync.anchorPageIndex + 1;

    final returnLeaderBtn = showReturnToLeader
        ? FilledButton.tonalIcon(
            key: const ValueKey('comic_return_to_leader_btn'),
            onPressed: adapter.returnToLeader,
            style: FilledButton.styleFrom(
              backgroundColor: hudBg,
              foregroundColor: colorScheme.onSurface,
              minimumSize: isCompactHeight ? const Size(0, 34) : null,
              padding: isCompactHeight
                  ? const EdgeInsets.symmetric(horizontal: 12, vertical: 6)
                  : null,
              tapTargetSize: isCompactHeight
                  ? MaterialTapTargetSize.shrinkWrap
                  : null,
              side: BorderSide(
                color: tokens.semanticWarning.withValues(alpha: 0.55),
              ),
            ),
            icon: Icon(
              Icons.my_location_rounded,
              size: 15,
              color: tokens.semanticWarning,
            ),
            label: Text(
              leaderName == null
                  ? '等待领读者'
                  : sync.isDetached
                      ? '已暂离领读 · 回到$leaderName第 $leaderPage 页'
                      : '回到$leaderName所在页（第 $leaderPage 页）',
            ),
          )
        : null;

    final returnOriginBtn = adapter.returnOriginPageIndex != null
        ? FilledButton.tonalIcon(
            key: const ValueKey('comic_return_origin_btn'),
            onPressed: adapter.returnToOriginPage,
            style: isCompactHeight
                ? FilledButton.styleFrom(
                    minimumSize: const Size(0, 34),
                    padding:
                        const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  )
                : null,
            icon: const Icon(Icons.undo_rounded, size: 15),
            label: Text(
              '返回我刚才的第 ${adapter.returnOriginPageIndex! + 1} 页',
            ),
          )
        : null;

    final nextChapter = adapter.nextChapter;
    final nearChapterEnd = total > 0 && current >= math.max(0, total - 2);
    final showNextChapterReady =
        nextChapter != null &&
        adapter.isNextChapterPrefetched &&
        nearChapterEnd;
    final canAdvanceNextChapter = sync.isSolo || sync.canControlRoom;
    final nextChapterLabel = nextChapter != null
        ? adapter.comic.chapterDisplayTitle(nextChapter)
        : '';

    final nextChapterReadyBanner = showNextChapterReady
        ? ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 340),
            child: canAdvanceNextChapter
                ? FilledButton.tonalIcon(
                    key: const ValueKey('comic_next_chapter_ready_banner'),
                    onPressed: onNextChapter,
                    style: FilledButton.styleFrom(
                      backgroundColor: hudBg,
                      foregroundColor: colorScheme.onSurface,
                      minimumSize: isCompactHeight ? const Size(0, 34) : null,
                      padding: EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: isCompactHeight ? 6 : 9,
                      ),
                      tapTargetSize: isCompactHeight
                          ? MaterialTapTargetSize.shrinkWrap
                          : null,
                      side: BorderSide(
                        color: colorScheme.primary.withValues(alpha: 0.42),
                      ),
                    ),
                    icon: Icon(
                      Icons.bolt_rounded,
                      size: 16,
                      color: colorScheme.primary,
                    ),
                    label: Text(
                      '下一话已就绪 · $nextChapterLabel',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  )
                : Container(
                    key: const ValueKey('comic_next_chapter_ready_banner'),
                    padding: EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: isCompactHeight ? 5 : 7,
                    ),
                    decoration: BoxDecoration(
                      color: hudBg,
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(
                        color: CadenceHudSurface.subtleBorder(colorScheme),
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.bolt_rounded,
                          size: 15,
                          color: colorScheme.primary,
                        ),
                        const SizedBox(width: 6),
                        Flexible(
                          child: Text(
                            '下一话已预热 · $nextChapterLabel',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.labelMedium?.copyWith(
                              color: colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
          )
        : null;

    return SafeArea(
      top: false,
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          12,
          0,
          12,
          (isCompactHeight ? 6 : 10) + extraBottom,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (isCompactHeight) ...[
              if (returnLeaderBtn != null ||
                  returnOriginBtn != null ||
                  nextChapterReadyBanner != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Wrap(
                    alignment: WrapAlignment.center,
                    spacing: 8,
                    runSpacing: 4,
                    children: [
                      if (returnLeaderBtn != null) returnLeaderBtn,
                      if (returnOriginBtn != null) returnOriginBtn,
                      if (nextChapterReadyBanner != null)
                        nextChapterReadyBanner,
                    ],
                  ),
                ),
            ] else ...[
              if (returnLeaderBtn != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: returnLeaderBtn,
                ),
              if (returnOriginBtn != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: returnOriginBtn,
                ),
              if (nextChapterReadyBanner != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: nextChapterReadyBanner,
                ),
            ],
            AnimatedSlide(
              offset: hudVisible ? Offset.zero : const Offset(0, 1.2),
              duration: CadenceTokens.modeTransitionDuration,
              curve: CadenceTokens.modeTransitionCurve,
              child: AnimatedOpacity(
                opacity: hudVisible ? 1.0 : 0.0,
                duration: CadenceTokens.modeTransitionDuration,
                child: IgnorePointer(
                  ignoring: !hudVisible,
                  child: Center(
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                        maxWidth: useSingleRowDock ? 720 : 560,
                      ),
                      child: Container(
                        key: const ValueKey('comic_reader_bottom_bar'),
                        padding: EdgeInsets.fromLTRB(
                          10,
                          useSingleRowDock ? 4 : 6,
                          10,
                          useSingleRowDock ? 4 : 6,
                        ),
                        decoration: BoxDecoration(
                          color: hudBg,
                          borderRadius: BorderRadius.circular(24),
                          border: Border.all(
                            color: CadenceHudSurface.subtleBorder(colorScheme),
                          ),
                          boxShadow: CadenceHudSurface.capsuleShadow(colorScheme),
                        ),
                        child: useSingleRowDock
                            ? SizedBox(
                                height: 44,
                                child: Row(
                                  children: [
                                    IconButton(
                                      key: const ValueKey(
                                        'comic_prev_chapter_btn',
                                      ),
                                      tooltip: '上一话',
                                      constraints: const BoxConstraints(
                                        minWidth: 40,
                                        minHeight: 40,
                                      ),
                                      onPressed: adapter.previousChapter == null
                                          ? null
                                          : onPreviousChapter,
                                      icon: const Icon(
                                        Icons.skip_previous_rounded,
                                        size: 20,
                                      ),
                                    ),
                                    if (total > 1) ...[
                                      Text(
                                        isRtlPaged
                                            ? '$total'
                                            : '${current + 1}',
                                        style: CadenceTypography.tabular(
                                          theme.textTheme.labelSmall ??
                                              const TextStyle(),
                                        ),
                                      ),
                                      Expanded(
                                        child: Directionality(
                                          textDirection: isRtlPaged
                                              ? TextDirection.rtl
                                              : TextDirection.ltr,
                                          child: SliderTheme(
                                            data: SliderTheme.of(context)
                                                .copyWith(
                                              trackHeight: 3.5,
                                              showValueIndicator:
                                                  ShowValueIndicator.onDrag,
                                              thumbShape:
                                                  const RoundSliderThumbShape(
                                                enabledThumbRadius: 6,
                                              ),
                                            ),
                                            child: Slider(
                                              key: const ValueKey(
                                                'comic_reader_page_slider',
                                              ),
                                              min: 0,
                                              max: (total - 1).toDouble(),
                                              divisions: total - 1,
                                              label: '第 ${current + 1} 页',
                                              value: current
                                                  .clamp(0, total - 1)
                                                  .toDouble(),
                                              onChanged: (v) =>
                                                  onSeekPage(v.round()),
                                            ),
                                          ),
                                        ),
                                      ),
                                      Text(
                                        isRtlPaged
                                            ? '${current + 1}'
                                            : '$total',
                                        style: CadenceTypography.tabular(
                                          theme.textTheme.labelSmall ??
                                              const TextStyle(),
                                        ),
                                      ),
                                    ] else
                                      Expanded(
                                        child: Center(
                                          child: Text(
                                            total == 1
                                                ? '第 1 / 1 页'
                                                : '加载中…',
                                            style: CadenceTypography.tabular(
                                              theme.textTheme.labelSmall ??
                                                  const TextStyle(),
                                            ),
                                          ),
                                        ),
                                      ),
                                    IconButton(
                                      key: const ValueKey(
                                        'comic_next_chapter_btn',
                                      ),
                                      tooltip: '下一话',
                                      constraints: const BoxConstraints(
                                        minWidth: 40,
                                        minHeight: 40,
                                      ),
                                      onPressed: adapter.nextChapter == null
                                          ? null
                                          : onNextChapter,
                                      icon: const Icon(
                                        Icons.skip_next_rounded,
                                        size: 20,
                                      ),
                                    ),
                                    IconButton(
                                      key: const ValueKey(
                                        'comic_bottom_chapters_btn',
                                      ),
                                      tooltip: '目录',
                                      constraints: const BoxConstraints(
                                        minWidth: 40,
                                        minHeight: 40,
                                      ),
                                      onPressed: onOpenChapters,
                                      icon: const Icon(
                                        Icons.menu_book_outlined,
                                        size: 19,
                                      ),
                                    ),
                                    IconButton(
                                      key: const ValueKey(
                                        'comic_mode_cycle_btn',
                                      ),
                                      tooltip: adapter.readingMode.label,
                                      constraints: const BoxConstraints(
                                        minWidth: 40,
                                        minHeight: 40,
                                      ),
                                      onPressed: onCycleReadingMode,
                                      icon: const Icon(
                                        Icons.chrome_reader_mode_outlined,
                                        size: 19,
                                      ),
                                    ),
                                    IconButton(
                                      key: const ValueKey(
                                        'comic_bottom_settings_btn',
                                      ),
                                      tooltip: '设置',
                                      constraints: const BoxConstraints(
                                        minWidth: 40,
                                        minHeight: 40,
                                      ),
                                      onPressed: onOpenSettings,
                                      icon: const Icon(
                                        Icons.tune_rounded,
                                        size: 19,
                                      ),
                                    ),
                                    if (onOpenSpace != null)
                                      IconButton(
                                        key: const ValueKey(
                                          'comic_bottom_space_btn',
                                        ),
                                        tooltip: sync.isSolo ? '一起看' : '同看',
                                        constraints: const BoxConstraints(
                                          minWidth: 40,
                                          minHeight: 40,
                                        ),
                                        onPressed: onOpenSpace,
                                        icon: Icon(
                                          sync.isSolo
                                              ? Icons.group_add_outlined
                                              : Icons.people_rounded,
                                          size: 19,
                                        ),
                                      ),
                                  ],
                                ),
                              )
                            : Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            // Mihon capsule row 1: prev chapter + page scrubber + next chapter
                            SizedBox(
                              height: 44,
                              child: Row(
                                children: [
                                  IconButton(
                                    key: const ValueKey('comic_prev_chapter_btn'),
                                    tooltip: '上一话',
                                    constraints: const BoxConstraints(
                                      minWidth: 44,
                                      minHeight: 44,
                                    ),
                                    onPressed: adapter.previousChapter == null
                                        ? null
                                        : onPreviousChapter,
                                    icon: const Icon(
                                      Icons.skip_previous_rounded,
                                      size: 21,
                                    ),
                                  ),
                                  if (total > 1) ...[
                                    Padding(
                                      padding: const EdgeInsets.only(left: 2),
                                      child: Text(
                                        isRtlPaged ? '$total' : '${current + 1}',
                                        style: CadenceTypography.tabular(
                                          theme.textTheme.labelSmall ??
                                              const TextStyle(),
                                        ),
                                      ),
                                    ),
                                    Expanded(
                                      child: Directionality(
                                        textDirection: isRtlPaged
                                            ? TextDirection.rtl
                                            : TextDirection.ltr,
                                        child: SliderTheme(
                                          data: SliderTheme.of(context).copyWith(
                                            trackHeight: 3.5,
                                            showValueIndicator:
                                                ShowValueIndicator.onDrag,
                                            thumbShape:
                                                const RoundSliderThumbShape(
                                              enabledThumbRadius: 6,
                                            ),
                                          ),
                                          child: Slider(
                                            key: const ValueKey(
                                              'comic_reader_page_slider',
                                            ),
                                            min: 0,
                                            max: (total - 1).toDouble(),
                                            divisions: total - 1,
                                            label: '第 ${current + 1} 页',
                                            value: current
                                                .clamp(0, total - 1)
                                                .toDouble(),
                                            onChanged: (v) =>
                                                onSeekPage(v.round()),
                                          ),
                                        ),
                                      ),
                                    ),
                                    Padding(
                                      padding: const EdgeInsets.only(right: 2),
                                      child: Text(
                                        isRtlPaged ? '${current + 1}' : '$total',
                                        style: CadenceTypography.tabular(
                                          theme.textTheme.labelSmall ??
                                              const TextStyle(),
                                        ),
                                      ),
                                    ),
                                  ] else
                                    Expanded(
                                      child: Center(
                                        child: Text(
                                          total == 1 ? '第 1 / 1 页' : '加载中…',
                                          style: CadenceTypography.tabular(
                                            theme.textTheme.labelSmall ??
                                                const TextStyle(),
                                          ),
                                        ),
                                      ),
                                    ),
                                  IconButton(
                                    key: const ValueKey('comic_next_chapter_btn'),
                                    tooltip: '下一话',
                                    constraints: const BoxConstraints(
                                      minWidth: 44,
                                      minHeight: 44,
                                    ),
                                    onPressed: adapter.nextChapter == null
                                        ? null
                                        : onNextChapter,
                                    icon: const Icon(
                                      Icons.skip_next_rounded,
                                      size: 21,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            // Mihon capsule row 2: concise icon actions
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                              children: [
                                _BottomActionItem(
                                  buttonKey: const ValueKey(
                                    'comic_bottom_chapters_btn',
                                  ),
                                  icon: Icons.menu_book_outlined,
                                  label: '目录',
                                  onTap: onOpenChapters,
                                ),
                                _BottomActionItem(
                                  buttonKey:
                                      const ValueKey('comic_mode_cycle_btn'),
                                  icon: Icons.chrome_reader_mode_outlined,
                                  label: adapter.readingMode.label,
                                  onTap: onCycleReadingMode,
                                ),
                                _BottomActionItem(
                                  buttonKey: const ValueKey(
                                    'comic_bottom_settings_btn',
                                  ),
                                  icon: Icons.tune_rounded,
                                  label: '设置',
                                  onTap: onOpenSettings,
                                ),
                                if (onOpenSpace != null)
                                  _BottomActionItem(
                                    buttonKey: const ValueKey(
                                      'comic_bottom_space_btn',
                                    ),
                                    icon: sync.isSolo
                                        ? Icons.group_add_outlined
                                        : Icons.people_rounded,
                                    label: sync.isSolo ? '一起看' : '同看',
                                    onTap: onOpenSpace,
                                  ),
                              ],
                            ),
                          ],
                        ),
                      ),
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

enum _ReaderSettingsTab { reading, display, coRead }

/// Shared panel content for Desktop non-blocking right drawer (`340dp`) and
/// Mobile `ModalBottomSheet` (`SafeArea(top: false)` + `cadenceExtraBottomClearance`).
///
/// Features Mihon-style grouped settings tabs (`阅读` · `画面` · `同看`) so
/// users can tweak reading layout, visual canvas, or co-read controls cleanly
/// without vertical form overload.
class ComicReaderDrawerContent extends StatefulWidget {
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
  State<ComicReaderDrawerContent> createState() =>
      _ComicReaderDrawerContentState();
}

class _ComicReaderDrawerContentState extends State<ComicReaderDrawerContent> {
  _ReaderSettingsTab _settingsTab = _ReaderSettingsTab.reading;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final extraBottom = cadenceExtraBottomClearance(context);
    final title = switch (widget.kind) {
      ComicReaderDrawerKind.chapters => '目录选话',
      ComicReaderDrawerKind.settings => '阅读设置',
      ComicReaderDrawerKind.space =>
        widget.adapter.syncState.isSolo ? '邀请一起看' : '同看空间',
      ComicReaderDrawerKind.none => '',
    };

    return Material(
      key: ValueKey('comic_reader_drawer_${widget.kind.name}'),
      color: colorScheme.surface,
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: widget.isSideDrawer
              ? Border(
                  left: BorderSide(
                    color: CadenceHudSurface.subtleBorder(colorScheme),
                  ),
                )
              : null,
        ),
        child: SafeArea(
          top: widget.isSideDrawer,
          left: !widget.isSideDrawer,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: EdgeInsets.fromLTRB(
                  18,
                  widget.isSideDrawer ? 10 : 2,
                  8,
                  8,
                ),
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
                      onPressed: widget.onClose,
                      icon: const Icon(Icons.close_rounded, size: 20),
                    ),
                  ],
                ),
              ),
              if (widget.kind == ComicReaderDrawerKind.settings)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                  child: SegmentedButton<_ReaderSettingsTab>(
                    key: const ValueKey('comic_settings_group_tabs'),
                    showSelectedIcon: false,
                    style: const ButtonStyle(
                      visualDensity: VisualDensity.compact,
                    ),
                    segments: const [
                      ButtonSegment(
                        value: _ReaderSettingsTab.reading,
                        label: Text(
                          '阅读',
                          key: ValueKey('comic_settings_tab_reading'),
                        ),
                      ),
                      ButtonSegment(
                        value: _ReaderSettingsTab.display,
                        label: Text(
                          '画面',
                          key: ValueKey('comic_settings_tab_display'),
                        ),
                      ),
                      ButtonSegment(
                        value: _ReaderSettingsTab.coRead,
                        label: Text(
                          '同看',
                          key: ValueKey('comic_settings_tab_coread'),
                        ),
                      ),
                    ],
                    selected: {_settingsTab},
                    onSelectionChanged: (sel) =>
                        setState(() => _settingsTab = sel.first),
                  ),
                ),
              const Divider(height: 1),
              Expanded(
                child: SingleChildScrollView(
                  padding: EdgeInsets.fromLTRB(16, 14, 16, 20 + extraBottom),
                  child: switch (widget.kind) {
                    ComicReaderDrawerKind.chapters =>
                      _buildChaptersBody(context),
                    ComicReaderDrawerKind.settings => switch (_settingsTab) {
                        _ReaderSettingsTab.reading =>
                          _buildReadingSettingsGroup(context),
                        _ReaderSettingsTab.display =>
                          _buildDisplaySettingsGroup(context),
                        _ReaderSettingsTab.coRead => _buildSpaceBody(context),
                      },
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
    final chapters = widget.adapter.comic.chapters;
    final displayTitles = ComicChapterItem.resolveDisplayTitles(chapters);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < chapters.length; i++) ...[
          if (i > 0) const Divider(height: 1, indent: 12, endIndent: 12),
          Builder(
            builder: (context) {
              final chapter = chapters[i];
              final isCurrent =
                  chapter.chapterId == widget.adapter.currentChapter.chapterId;
              final isRead =
                  widget.adapter.comic.isChapterRead(chapter.chapterId);
              return Material(
                key: ValueKey('comic_drawer_chapter_${chapter.chapterId}'),
                color: isCurrent
                    ? colorScheme.primaryContainer.withValues(alpha: 0.72)
                    : Colors.transparent,
                borderRadius: BorderRadius.circular(12),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: () => widget.onSelectChapter(chapter),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 12,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          displayTitles[chapter.chapterId] ??
                              chapter.displayTitle,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: isCurrent
                                ? colorScheme.onPrimaryContainer
                                : isRead
                                    ? colorScheme.onSurfaceVariant
                                        .withValues(alpha: 0.56)
                                    : colorScheme.onSurface,
                            fontWeight:
                                isCurrent ? FontWeight.w600 : FontWeight.w500,
                          ),
                        ),
                        if (chapter.formattedUpdatedAt != null ||
                            chapter.pageCount != null ||
                            isRead) ...[
                          const SizedBox(height: 3),
                          Text(
                            [
                              if (chapter.formattedUpdatedAt != null)
                                chapter.formattedUpdatedAt!,
                              if (chapter.pageCount != null)
                                '${chapter.pageCount} 页',
                              if (isRead) '已读',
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
              );
            },
          ),
        ],
      ],
    );
  }

  Widget _buildReadingSettingsGroup(BuildContext context) {
    final theme = Theme.of(context);
    final adapter = widget.adapter;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('阅读方式', style: theme.textTheme.titleSmall),
        const SizedBox(height: 10),
        SizedBox(
          width: double.infinity,
          child: SegmentedButton<ComicReadingMode>(
            key: const ValueKey('comic_settings_mode_segmented'),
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
            selected: {adapter.readingMode},
            onSelectionChanged: (sel) => adapter.setReadingMode(sel.first),
          ),
        ),
        if (adapter.readingMode == ComicReadingMode.doublePage &&
            !widget.isWideViewport) ...[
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
        Text('预加载与缓存', style: theme.textTheme.titleSmall),
        const SizedBox(height: 10),
        SizedBox(
          width: double.infinity,
          child: SegmentedButton<int>(
            key: const ValueKey('comic_drawer_preload_ahead_segmented'),
            showSelectedIcon: false,
            segments: [
              for (final count in ComicPreferences.supportedPreloadAheadPages)
                ButtonSegment<int>(
                  value: count,
                  label: Text('$count 页'),
                ),
            ],
            selected: {adapter.preloadAheadPages},
            onSelectionChanged: (sel) => adapter.setPreloadAheadPages(sel.first),
          ),
        ),
        const SizedBox(height: 8),
        SwitchListTile(
          key: const ValueKey('comic_drawer_prefetch_next_switch'),
          contentPadding: EdgeInsets.zero,
          title: const Text('自动预取下一话'),
          subtitle: const Text('接近末页时后台预热下一话前几页'),
          value: adapter.prefetchNextChapter,
          onChanged: adapter.setPrefetchNextChapter,
        ),
      ],
    );
  }

  Widget _buildDisplaySettingsGroup(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final adapter = widget.adapter;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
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
        if (widget.isWideViewport) ...[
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
          key: const ValueKey('comic_settings_corner_badge_switch'),
          contentPadding: EdgeInsets.zero,
          title: const Text('角落常驻微页码'),
          subtitle: const Text('收起浮层时显示轻淡页码'),
          value: adapter.showCornerPageBadge,
          onChanged: adapter.setShowCornerPageBadge,
        ),
      ],
    );
  }

  Widget _buildSpaceBody(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final adapter = widget.adapter;
    final sync = adapter.syncState;

    if (sync.isSolo) {
      return _ComicPromoteForm(
        adapter: adapter,
        serverBaseUrl: widget.serverBaseUrl,
        nickname: widget.nickname,
        onDone: widget.onClose,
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
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                sync.spaceName.isNotEmpty
                    ? sync.spaceName
                    : (sync.isDuo ? '情侣房' : '多人房'),
                style: theme.textTheme.titleSmall,
              ),
              if (sync.roomDescription.isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(
                  sync.roomDescription,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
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
                '当前同步方式：${sync.followMode.labelFor(sync.mode)}${sync.isParty ? ' · ${sync.controlMode == 'HOST_ONLY' ? '主持人模式' : '共同操作'}' : ''}',
                style: theme.textTheme.bodySmall,
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        SegmentedButton<ComicFollowMode>(
          showSelectedIcon: false,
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
        if (sync.isParty) ...[
          const SizedBox(height: 18),
          _ComicPartyManageEmbedded(adapter: adapter),
        ],
        if (adapter.onOpenContentSwitcher != null) ...[
          const SizedBox(height: 16),
          FilledButton.tonalIcon(
            key: const ValueKey('comic_drawer_switch_content_btn'),
            onPressed: () {
              widget.onClose();
              adapter.onOpenContentSwitcher?.call();
            },
            icon: const Icon(Icons.swap_horiz_rounded, size: 18),
            label: Text(
              sync.canControlRoom ? '切换房间内容（影视 / 漫画）' : '查看房间内容',
            ),
          ),
        ],
        const SizedBox(height: 20),
        OutlinedButton.icon(
          key: const ValueKey('comic_detach_solo_btn'),
          onPressed: () {
            adapter.detachToSolo();
            widget.onClose();
          },
          icon: const Icon(Icons.logout_rounded, size: 18),
          label: const Text('退回单人阅读'),
        ),
      ],
    );
  }
}

class _ComicPromoteForm extends StatefulWidget {
  final ComicReaderAdapter adapter;
  final String serverBaseUrl;
  final String nickname;
  final VoidCallback onDone;

  const _ComicPromoteForm({
    required this.adapter,
    required this.serverBaseUrl,
    required this.nickname,
    required this.onDone,
  });

  @override
  State<_ComicPromoteForm> createState() => _ComicPromoteFormState();
}

class _ComicPromoteFormState extends State<_ComicPromoteForm> {
  final _nameCtrl = TextEditingController();
  final _descCtrl = TextEditingController();
  String _partyControlMode = 'CO_CONTROL';

  @override
  void dispose() {
    _nameCtrl.dispose();
    _descCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final adapter = widget.adapter;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: colorScheme.surfaceContainer,
            borderRadius: BorderRadius.circular(14),
          ),
          child: Text(
            '当前进度：${adapter.comic.title} · ${adapter.comic.chapterDisplayTitle(adapter.currentChapter)} · 第 ${adapter.currentPageIndex + 1} 页',
            style: CadenceTypography.tabular(
              theme.textTheme.bodySmall ?? const TextStyle(),
            ),
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          key: const ValueKey('comic_promote_name_input'),
          controller: _nameCtrl,
          maxLength: 40,
          decoration: const InputDecoration(
            labelText: '房间名（可选）',
            hintText: '情侣房留空优先邀请最近共读的房间',
            isDense: true,
            counterText: '',
          ),
        ),
        const SizedBox(height: 10),
        TextField(
          key: const ValueKey('comic_promote_desc_input'),
          controller: _descCtrl,
          maxLength: 160,
          decoration: const InputDecoration(
            labelText: '多人房描述（可选）',
            hintText: '一句话简介',
            isDense: true,
            counterText: '',
          ),
        ),
        const SizedBox(height: 12),
        SegmentedButton<String>(
          key: const ValueKey('comic_promote_control_mode_segmented'),
          showSelectedIcon: false,
          style: const ButtonStyle(visualDensity: VisualDensity.compact),
          segments: const [
            ButtonSegment(value: 'CO_CONTROL', label: Text('共同操作')),
            ButtonSegment(value: 'HOST_ONLY', label: Text('主持人模式')),
          ],
          selected: {_partyControlMode},
          onSelectionChanged: (sel) =>
              setState(() => _partyControlMode = sel.first),
        ),
        const SizedBox(height: 14),
        FilledButton.icon(
          key: const ValueKey('comic_promote_duo_btn'),
          onPressed: () async {
            await adapter.promoteToCoRead(
              targetMode: SessionMode.duoPrivate,
              serverUrl: widget.serverBaseUrl,
              nickname: widget.nickname,
              maxMembers: 2,
              spaceName: _nameCtrl.text.trim(),
            );
            widget.onDone();
          },
          icon: const Icon(Icons.favorite_outline_rounded, size: 18),
          label: const Text('热升级为情侣房共读'),
        ),
        const SizedBox(height: 10),
        FilledButton.tonalIcon(
          key: const ValueKey('comic_promote_party_btn'),
          onPressed: () async {
            await adapter.promoteToCoRead(
              targetMode: SessionMode.partyRoom,
              serverUrl: widget.serverBaseUrl,
              nickname: widget.nickname,
              maxMembers: 8,
              spaceName: _nameCtrl.text.trim(),
              description: _descCtrl.text.trim(),
              controlMode: _partyControlMode,
            );
            widget.onDone();
          },
          icon: const Icon(Icons.groups_outlined, size: 18),
          label: const Text('热升级为多人房共读'),
        ),
      ],
    );
  }
}

class _ComicPartyManageEmbedded extends StatefulWidget {
  final ComicReaderAdapter adapter;

  const _ComicPartyManageEmbedded({required this.adapter});

  @override
  State<_ComicPartyManageEmbedded> createState() =>
      _ComicPartyManageEmbeddedState();
}

class _ComicPartyManageEmbeddedState extends State<_ComicPartyManageEmbedded> {
  late TextEditingController _nameCtrl;
  late TextEditingController _descCtrl;
  late String _draftControlMode;
  String? _validationError;

  @override
  void initState() {
    super.initState();
    final sync = widget.adapter.syncState;
    _nameCtrl = TextEditingController(text: sync.spaceName);
    _descCtrl = TextEditingController(text: sync.roomDescription);
    _draftControlMode = sync.controlMode;
  }

  @override
  void didUpdateWidget(covariant _ComicPartyManageEmbedded oldWidget) {
    super.didUpdateWidget(oldWidget);
    final sync = widget.adapter.syncState;
    if (_nameCtrl.text.isEmpty && sync.spaceName.isNotEmpty) {
      _nameCtrl.text = sync.spaceName;
    }
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _descCtrl.dispose();
    super.dispose();
  }

  void _saveSettings() {
    final name = roomText(_nameCtrl.text, 40);
    if (name == null || name.isEmpty) {
      setState(() => _validationError = '房间名需为 1–40 字纯文本');
      return;
    }
    final desc = roomText(_descCtrl.text, 160);
    if (desc == null) {
      setState(() => _validationError = '房间描述需为 160 字以内纯文本');
      return;
    }
    setState(() => _validationError = null);
    widget.adapter.updateRoomSettings(
      spaceName: name,
      description: desc,
      controlMode: _draftControlMode,
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final sync = widget.adapter.syncState;
    final showReclaim =
        sync.isOwner && !sync.isPresenter && sync.ownerId.isNotEmpty;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('成员与主持人', style: theme.textTheme.titleSmall),
        const SizedBox(height: 8),
        if (showReclaim) ...[
          FilledButton.tonalIcon(
            key: const ValueKey('party_reclaim_presenter_btn'),
            onPressed: () => widget.adapter.transferPresenter(sync.ownerId),
            icon: const Icon(Icons.settings_backup_restore_rounded, size: 17),
            label: const Text('收回主持人'),
          ),
          const SizedBox(height: 8),
        ],
        for (final m in sync.members)
          Padding(
            key: ValueKey('party_member_row_${m.deviceId}'),
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Row(
              children: [
                CircleAvatar(
                  radius: 14,
                  backgroundColor: CadenceTypography.memberColorFor(m.colorHex),
                  foregroundColor: Colors.white,
                  child: Text(
                    m.nickname.isNotEmpty ? m.nickname.characters.first : '友',
                    style: const TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Wrap(
                    spacing: 4,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(m.nickname, style: theme.textTheme.bodySmall),
                      if (m.isHost || m.deviceId == sync.ownerId)
                        _ComicRolePill(
                          key: ValueKey('member_badge_owner_${m.deviceId}'),
                          label: '房主',
                          bg: colorScheme.primaryContainer,
                          fg: colorScheme.onPrimaryContainer,
                        ),
                      if (m.isPresenter ||
                          (sync.presenterId.isNotEmpty &&
                              m.deviceId == sync.presenterId))
                        _ComicRolePill(
                          key: ValueKey('member_badge_presenter_${m.deviceId}'),
                          label: '主持人',
                          bg: colorScheme.secondaryContainer,
                          fg: colorScheme.onSecondaryContainer,
                        ),
                    ],
                  ),
                ),
                if (sync.canTransferPresenter &&
                    m.isOnline &&
                    m.deviceId != sync.presenterId &&
                    m.deviceId != sync.myDeviceId)
                  TextButton(
                    key: ValueKey('party_transfer_presenter_${m.deviceId}'),
                    onPressed: () =>
                        widget.adapter.transferPresenter(m.deviceId),
                    style: TextButton.styleFrom(
                      minimumSize: const Size(0, 32),
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                    ),
                    child: const Text('移交主持人'),
                  ),
              ],
            ),
          ),
        if (sync.canManageRoom) ...[
          const SizedBox(height: 14),
          const Divider(height: 1),
          const SizedBox(height: 14),
          Text(
            '房间设置',
            key: const ValueKey('party_room_settings_section'),
            style: theme.textTheme.titleSmall,
          ),
          const SizedBox(height: 10),
          TextField(
            key: const ValueKey('party_settings_name_input'),
            controller: _nameCtrl,
            maxLength: 40,
            decoration: const InputDecoration(
              labelText: '房间名',
              isDense: true,
              counterText: '',
            ),
          ),
          const SizedBox(height: 10),
          TextField(
            key: const ValueKey('party_settings_desc_input'),
            controller: _descCtrl,
            maxLength: 160,
            decoration: const InputDecoration(
              labelText: '房间描述（可选）',
              isDense: true,
              counterText: '',
            ),
          ),
          const SizedBox(height: 10),
          SegmentedButton<String>(
            key: const ValueKey('party_settings_control_mode_segmented'),
            showSelectedIcon: false,
            style: const ButtonStyle(visualDensity: VisualDensity.compact),
            segments: const [
              ButtonSegment(
                value: 'CO_CONTROL',
                label: Text('共同操作', key: ValueKey('party_settings_mode_co')),
              ),
              ButtonSegment(
                value: 'HOST_ONLY',
                label: Text(
                  '主持人模式',
                  key: ValueKey('party_settings_mode_host'),
                ),
              ),
            ],
            selected: {_draftControlMode},
            onSelectionChanged: (sel) =>
                setState(() => _draftControlMode = sel.first),
          ),
          const SizedBox(height: 8),
          SwitchListTile(
            key: const ValueKey('party_settings_lock_switch'),
            contentPadding: EdgeInsets.zero,
            title: const Text('锁定房间'),
            value: sync.isLocked,
            onChanged: (_) => widget.adapter.toggleRoomLock(),
          ),
          if (_validationError != null) ...[
            Text(
              _validationError!,
              style: theme.textTheme.labelSmall?.copyWith(
                color: colorScheme.error,
              ),
            ),
            const SizedBox(height: 6),
          ],
          FilledButton(
            key: const ValueKey('party_settings_save_btn'),
            onPressed: _saveSettings,
            child: const Text('保存设置'),
          ),
        ],
      ],
    );
  }
}

class _ComicRolePill extends StatelessWidget {
  final String label;
  final Color bg;
  final Color fg;

  const _ComicRolePill({
    super.key,
    required this.label,
    required this.bg,
    required this.fg,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        label,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
              color: fg,
              fontSize: 10,
              fontWeight: FontWeight.w600,
            ),
      ),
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
                          child: const Text('前往扩展'),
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
