import '../../../core/protocol/ws_models.dart';
import '../../../core/sync/sync_session_controller.dart';
import '../../../theme/apple_hig_widgets.dart';
import '../../../theme/cadence_theme.dart';
import '../../../theme/material_compat.dart';

/// Distraction-free cinema top HUD bar layered over the pure-black video canvas.
/// Keeps chrome whisper-quiet: back button, single-line title, minimal mode
/// capsule (co-watch only), and clean icon actions on the right.
class WatchTopHud extends StatelessWidget {
  final SyncSessionController session;
  final SharedMediaDescriptor? currentMedia;
  final String? displayControlMode;
  final int pokeCooldownSeconds;
  final bool bubblesHidden;
  final bool duoReactionsOpen;
  final VoidCallback onBack;
  final VoidCallback onOpenHotPromote;
  final VoidCallback onOpenEpisodes;
  final VoidCallback? onOpenContentSwitcher;
  final VoidCallback onTriggerPoke;
  final VoidCallback? onToggleDuoReactions;
  final VoidCallback onDetachToSolo;
  final VoidCallback onCopyCode;
  final VoidCallback onOpenMembers;
  final VoidCallback? onOpenRoomSettings;
  final VoidCallback onToggleBubbles;
  final VoidCallback? onToggleControlMode;

  const WatchTopHud({
    super.key,
    required this.session,
    required this.currentMedia,
    this.displayControlMode,
    required this.pokeCooldownSeconds,
    required this.bubblesHidden,
    this.duoReactionsOpen = false,
    required this.onBack,
    required this.onOpenHotPromote,
    required this.onOpenEpisodes,
    this.onOpenContentSwitcher,
    required this.onTriggerPoke,
    this.onToggleDuoReactions,
    required this.onDetachToSolo,
    required this.onCopyCode,
    required this.onOpenMembers,
    this.onOpenRoomSettings,
    required this.onToggleBubbles,
    this.onToggleControlMode,
  });

  static const Color _hudDuoAccent = Color(0xFFFF9FB3);
  static const Color _hudPartyAccent = Color(0xFFBDBBFF);
  static const Color _hudSuccess = Color(0xFF30D158);
  static const Color _hudWarning = Color(0xFFFF9F0A);

  @override
  Widget build(BuildContext context) {
    final tokens = context.cadence;
    final controls = switch (session.mode) {
      SessionMode.solo => _buildSoloTopBar(context),
      SessionMode.duoPrivate => _buildDuoTopBar(context),
      SessionMode.partyRoom => _buildPartyTopBar(context),
    };
    return ClipRRect(
      borderRadius: BorderRadius.circular(24),
      child: AppleFrostedBar(
        tintColor: tokens.overlayHud,
        child: Material(
          type: MaterialType.transparency,
          child: controls,
        ),
      ),
    );
  }

  Widget _buildSoloTopBar(BuildContext context) {
    final tokens = context.cadence;
    final title = currentMedia?.title ?? '播放';
    final ep = currentMedia?.episodeTitle ?? '';
    final fullTitle = ep.isNotEmpty ? '$title · $ep' : title;

    return Row(
      children: [
        _HudIconButton(
          key: const ValueKey('watch_back_btn'),
          icon: Icons.chevron_left_rounded,
          tooltip: '返回',
          onTap: onBack,
        ),
        const SizedBox(width: 4),
        Expanded(
          child: Text(
            fullTitle,
            style: CadenceTypography.bodyCompact(
              tokens,
              color: tokens.videoHudForeground,
            ).copyWith(fontSize: 15, fontWeight: FontWeight.w600),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        const SizedBox(width: 4),
        _HudIconButton(
          key: const ValueKey('watch_hot_promote_btn'),
          icon: Icons.group_add_outlined,
          tooltip: '邀请一起看',
          onTap: onOpenHotPromote,
        ),
        _HudIconButton(
          key: const ValueKey('watch_episodes_btn'),
          icon: Icons.playlist_play_rounded,
          tooltip: '选集',
          onTap: onOpenEpisodes,
        ),
      ],
    );
  }

  Widget _buildDuoTopBar(BuildContext context) {
    final tokens = context.cadence;
    final partner = session.duoPartner;
    final code = session.activeCredentials?.inviteCode;
    final title = currentMedia?.title ??
        (session.spaceName.isNotEmpty ? session.spaceName : '私密双人空间');
    final ep = currentMedia?.episodeTitle ?? '';
    final fullTitle = ep.isNotEmpty ? '$title · $ep' : title;

    final statusWidget = partner != null
        ? _DuoCompactPill(partner: partner)
        : (code != null && code.isNotEmpty)
            ? _HudPill(
                key: const ValueKey('watch_duo_copy_code_btn'),
                icon: Icons.copy_rounded,
                iconColor: _hudDuoAccent,
                label: CadenceTypography.formatRoomCode(code),
                tabularLabel: true,
                borderColor: _hudDuoAccent.withValues(alpha: 0.45),
                onTap: onCopyCode,
              )
            : const _HudPill(
                icon: Icons.favorite_rounded,
                iconColor: _hudDuoAccent,
                label: '等待伴侣',
                onTap: null,
              );

    final pokeWidget = _HudPill(
      key: const ValueKey('watch_duo_poke_btn'),
      icon: Icons.touch_app_rounded,
      iconColor: _hudDuoAccent,
      label: pokeCooldownSeconds > 0 ? '戳一戳 (${pokeCooldownSeconds}s)' : '戳一戳',
      tabularLabel: pokeCooldownSeconds > 0,
      borderColor: _hudDuoAccent.withValues(alpha: 0.4),
      onTap: pokeCooldownSeconds > 0 ? null : onTriggerPoke,
    );

    final reactionWidget = onToggleDuoReactions == null
        ? null
        : _HudPill(
            key: const ValueKey('watch_duo_reaction_toggle_btn'),
            icon: duoReactionsOpen
                ? Icons.favorite_rounded
                : Icons.favorite_border_rounded,
            iconColor: _hudDuoAccent,
            label: '心意',
            borderColor: duoReactionsOpen
                ? _hudDuoAccent
                : _hudDuoAccent.withValues(alpha: 0.4),
            onTap: onToggleDuoReactions,
          );

    return LayoutBuilder(
      builder: (context, constraints) {
        final isNarrow = constraints.maxWidth < 560;
        if (isNarrow) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  _HudIconButton(
                    key: const ValueKey('watch_back_btn'),
                    icon: Icons.chevron_left_rounded,
                    tooltip: '返回',
                    onTap: onBack,
                  ),
                  const SizedBox(width: 4),
                  Expanded(
                    child: Text(
                      fullTitle,
                      style: CadenceTypography.bodyCompact(
                        tokens,
                        color: tokens.videoHudForeground,
                      ).copyWith(fontSize: 14.5, fontWeight: FontWeight.w600),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  if (onOpenContentSwitcher != null)
                    _HudIconButton(
                      key: const ValueKey('watch_switch_content_btn'),
                      icon: Icons.swap_horiz_rounded,
                      tooltip: '切换内容',
                      onTap: onOpenContentSwitcher!,
                    ),
                  _HudIconButton(
                    key: const ValueKey('watch_episodes_btn'),
                    icon: Icons.playlist_play_rounded,
                    tooltip: '选集',
                    onTap: onOpenEpisodes,
                  ),
                  _HudIconButton(
                    key: const ValueKey('watch_detach_solo_btn'),
                    icon: Icons.logout_rounded,
                    tooltip: '退出房间',
                    onTap: onDetachToSolo,
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  statusWidget,
                  pokeWidget,
                  if (reactionWidget != null) reactionWidget,
                ],
              ),
            ],
          );
        }

        return Row(
          children: [
            _HudIconButton(
              key: const ValueKey('watch_back_btn'),
              icon: Icons.chevron_left_rounded,
              tooltip: '返回',
              onTap: onBack,
            ),
            const SizedBox(width: 4),
            Expanded(
              child: Row(
                children: [
                  Flexible(
                    child: Text(
                      fullTitle,
                      style: CadenceTypography.bodyCompact(
                        tokens,
                        color: tokens.videoHudForeground,
                      ).copyWith(fontSize: 14.5, fontWeight: FontWeight.w600),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Flexible(child: statusWidget),
                ],
              ),
            ),
            const SizedBox(width: 8),
            pokeWidget,
            if (reactionWidget != null) ...[
              const SizedBox(width: 6),
              reactionWidget,
            ],
            const SizedBox(width: 4),
            if (onOpenContentSwitcher != null)
              _HudIconButton(
                key: const ValueKey('watch_switch_content_btn'),
                icon: Icons.swap_horiz_rounded,
                tooltip: '切换内容',
                onTap: onOpenContentSwitcher!,
              ),
            _HudIconButton(
              key: const ValueKey('watch_episodes_btn'),
              icon: Icons.playlist_play_rounded,
              tooltip: '选集',
              onTap: onOpenEpisodes,
            ),
            _HudIconButton(
              key: const ValueKey('watch_detach_solo_btn'),
              icon: Icons.logout_rounded,
              tooltip: '退出房间',
              onTap: onDetachToSolo,
            ),
          ],
        );
      },
    );
  }

  Widget _buildPartyTopBar(BuildContext context) {
    final tokens = context.cadence;
    final onlineMembers = session.members.where((m) => m.isOnline).toList();
    final visibleAvatars = onlineMembers.take(5).toList();
    final code = session.activeCredentials?.inviteCode;
    final roomTitle =
        session.spaceName.isNotEmpty ? session.spaceName : '好友放映厅';
    final effectiveMode = displayControlMode ?? session.controlMode;
    final isHostOnly = effectiveMode == 'HOST_ONLY';

    return LayoutBuilder(
      builder: (context, constraints) {
        final isNarrow = constraints.maxWidth < 520;
        final shownAvatars =
            isNarrow ? visibleAvatars.take(3).toList() : visibleAvatars;
        final adjustedOverflow = onlineMembers.length - shownAvatars.length;

        return Wrap(
          spacing: 6,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            _HudIconButton(
              key: const ValueKey('watch_back_btn'),
              icon: Icons.chevron_left_rounded,
              tooltip: '返回',
              onTap: onBack,
            ),
            InkWell(
              key: const ValueKey('watch_party_roster_pill'),
              onTap: onOpenMembers,
              borderRadius: BorderRadius.circular(tokens.radiusPill),
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
                decoration: BoxDecoration(
                  color: Colors.white10,
                  borderRadius: BorderRadius.circular(tokens.radiusPill),
                  border: Border.all(
                      color: tokens.videoHudBorder,
                      width: CadenceTokens.hairlineWidth),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      session.isRoomLocked
                          ? Icons.lock_rounded
                          : Icons.groups_rounded,
                      size: 15,
                      color:
                          session.isRoomLocked ? _hudWarning : _hudPartyAccent,
                    ),
                    const SizedBox(width: 6),
                    ConstrainedBox(
                      constraints: BoxConstraints(
                        maxWidth: isNarrow ? 92 : 140,
                      ),
                      child: Text(
                        roomTitle,
                        style: CadenceTypography.bodyCompact(
                          tokens,
                          color: tokens.videoHudForeground,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      '${onlineMembers.length}人',
                      style: CadenceTypography.tabular(
                        CadenceTypography.labelCaption(
                          tokens,
                          color: _hudPartyAccent,
                        ),
                      ),
                    ),
                    if (shownAvatars.isNotEmpty) ...[
                      const SizedBox(width: 8),
                      _AvatarCluster(
                        members: shownAvatars,
                        overflowCount: adjustedOverflow,
                      ),
                    ],
                  ],
                ),
              ),
            ),
            if (code != null && code.isNotEmpty && !session.isRoomLocked)
              _HudPill(
                key: const ValueKey('watch_party_copy_code_btn'),
                icon: Icons.copy_rounded,
                iconColor: _hudPartyAccent,
                label: CadenceTypography.formatRoomCode(code),
                tabularLabel: true,
                onTap: onCopyCode,
              ),
            _HudPill(
              key: const ValueKey('watch_party_control_mode_btn'),
              icon: isHostOnly ? Icons.shield_outlined : Icons.sync_alt_rounded,
              iconColor: isHostOnly ? _hudWarning : _hudPartyAccent,
              label: isHostOnly ? '主持人模式' : '共同操作',
              onTap: session.canManageRoom
                  ? (onToggleControlMode ?? session.toggleControlMode)
                  : null,
            ),
            if (session.presenterMember != null)
              _HudPill(
                key: const ValueKey('watch_party_presenter_pill'),
                icon: Icons.record_voice_over_outlined,
                iconColor: _hudPartyAccent,
                label: '主持：${session.presenterMember!.nickname}',
                onTap: onOpenMembers,
              ),
            if (session.canManageRoom && onOpenRoomSettings != null)
              _HudIconButton(
                key: const ValueKey('watch_party_settings_btn'),
                icon: Icons.tune_rounded,
                tooltip: '房间设置',
                onTap: onOpenRoomSettings!,
              ),
            if (session.canManageRoom)
              _HudPill(
                key: const ValueKey('watch_party_lock_btn'),
                icon: session.isRoomLocked
                    ? Icons.lock_rounded
                    : Icons.lock_open_rounded,
                iconColor: session.isRoomLocked
                    ? _hudWarning
                    : tokens.videoHudSecondary,
                label: session.isRoomLocked ? '已锁房' : '锁房',
                borderColor: session.isRoomLocked
                    ? _hudWarning.withValues(alpha: 0.5)
                    : tokens.videoHudBorder,
                onTap: session.toggleRoomLock,
              ),
            _HudIconButton(
              key: const ValueKey('watch_toggle_bubbles_btn'),
              icon: bubblesHidden
                  ? Icons.comments_disabled_outlined
                  : Icons.chat_bubble_outline_rounded,
              tooltip: bubblesHidden ? '开启弹幕' : '关闭弹幕',
              onTap: onToggleBubbles,
            ),
            if (onOpenContentSwitcher != null)
              _HudIconButton(
                key: const ValueKey('watch_switch_content_btn'),
                icon: Icons.swap_horiz_rounded,
                tooltip: session.canControlRoom ? '切换内容' : '查看内容（由主持人控制）',
                onTap: onOpenContentSwitcher!,
              ),
            _HudIconButton(
              key: const ValueKey('watch_episodes_btn'),
              icon: Icons.playlist_play_rounded,
              tooltip: '选集',
              onTap: onOpenEpisodes,
            ),
            _HudIconButton(
              key: const ValueKey('watch_detach_solo_btn'),
              icon: Icons.logout_rounded,
              tooltip: '退出房间',
              onTap: onDetachToSolo,
            ),
          ],
        );
      },
    );
  }
}

class _DuoCompactPill extends StatelessWidget {
  final RoomMemberPresence partner;

  const _DuoCompactPill({required this.partner});

  @override
  Widget build(BuildContext context) {
    final tokens = context.cadence;
    final (dotColor, label, hollow) = _presenceVisual();

    return Container(
      key: const ValueKey('watch_duo_status_capsule'),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: Colors.white10,
        borderRadius: BorderRadius.circular(tokens.radiusPill),
        border: Border.all(
          color: WatchTopHud._hudDuoAccent.withValues(alpha: 0.42),
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 7,
            height: 7,
            decoration: BoxDecoration(
              color: hollow ? Colors.transparent : dotColor,
              shape: BoxShape.circle,
              border: hollow ? Border.all(color: dotColor, width: 1.5) : null,
            ),
          ),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              '${partner.nickname} · $label',
              key: const ValueKey('watch_duo_partner_presence'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: CadenceTypography.labelCaption(
                tokens,
                color: tokens.videoHudForeground,
              ),
            ),
          ),
          const SizedBox(width: 7),
          Container(
            key: const ValueKey('watch_duo_lock_badge'),
            padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
            decoration: BoxDecoration(
              color: WatchTopHud._hudDuoAccent.withValues(alpha: 0.18),
              borderRadius: BorderRadius.circular(999),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(
                  Icons.lock_rounded,
                  size: 10,
                  color: WatchTopHud._hudDuoAccent,
                ),
                const SizedBox(width: 2),
                Text(
                  '2/2',
                  style: CadenceTypography.tabular(
                    CadenceTypography.labelMicro(
                      tokens,
                      color: WatchTopHud._hudDuoAccent,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  (Color, String, bool) _presenceVisual() {
    if (!partner.isOnline) {
      return (Colors.white54, '离线', false);
    }
    return switch (partner.state) {
      'BUFFERING' => (WatchTopHud._hudWarning, '缓冲中…', false),
      'BACKGROUND' => (Colors.white54, '后台', true),
      'DETACHED' => (WatchTopHud._hudWarning, '暂离', false),
      _ => (WatchTopHud._hudSuccess, '同步中', false),
    };
  }
}

class _AvatarCluster extends StatelessWidget {
  final List<RoomMemberPresence> members;
  final int overflowCount;

  const _AvatarCluster({
    required this.members,
    required this.overflowCount,
  });

  @override
  Widget build(BuildContext context) {
    final tokens = context.cadence;
    const double avatarSize = 22;
    const double step = 17;
    final totalWidth = avatarSize + (members.length - 1) * step;

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          width: totalWidth,
          height: avatarSize,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              for (int i = 0; i < members.length; i++)
                Positioned(
                  left: i * step,
                  child: _MemberAvatarDot(member: members[i]),
                ),
            ],
          ),
        ),
        if (overflowCount > 0) ...[
          const SizedBox(width: 5),
          Container(
            key: const ValueKey('watch_party_avatar_overflow'),
            padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
            decoration: BoxDecoration(
              color: Colors.white12,
              borderRadius: BorderRadius.circular(tokens.radiusPill),
            ),
            child: Text(
              '+$overflowCount',
              style: CadenceTypography.tabular(
                CadenceTypography.labelMicro(
                  tokens,
                  color: tokens.videoHudForeground,
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }
}

class _MemberAvatarDot extends StatelessWidget {
  final RoomMemberPresence member;

  const _MemberAvatarDot({required this.member});

  @override
  Widget build(BuildContext context) {
    final bg = CadenceTypography.memberColorFor(member.colorHex);
    final fg = bg.computeLuminance() > 0.45 ? Colors.black87 : Colors.white;
    final statusColor = !member.isOnline
        ? Colors.white54
        : switch (member.state) {
            'BUFFERING' => WatchTopHud._hudWarning,
            'BACKGROUND' || 'DETACHED' => Colors.white54,
            _ => WatchTopHud._hudSuccess,
          };

    return SizedBox(
      width: 22,
      height: 22,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Container(
            width: 22,
            height: 22,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: bg,
              shape: BoxShape.circle,
              border: Border.all(color: Colors.black87, width: 1.5),
            ),
            child: Text(
              member.nickname.isNotEmpty
                  ? member.nickname.characters.first
                  : '友',
              style: TextStyle(
                color: fg,
                fontSize: 10,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          Positioned(
            right: -1,
            bottom: -1,
            child: Container(
              width: 6.5,
              height: 6.5,
              decoration: BoxDecoration(
                color: statusColor,
                shape: BoxShape.circle,
                border: Border.all(color: Colors.black87, width: 1),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _HudIconButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  const _HudIconButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final tokens = context.cadence;
    // Guarantees >= 48x48dp touch hit target while keeping the circular chrome
    // visually whisper-quiet at 38x38dp over video frames.
    return Tooltip(
      message: tooltip,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onTap,
          customBorder: const CircleBorder(),
          child: SizedBox(
            width: 48,
            height: 48,
            child: Icon(icon, size: 22, color: tokens.videoHudForeground),
          ),
        ),
      ),
    );
  }
}

class _HudPill extends StatelessWidget {
  final IconData icon;
  final Color? iconColor;
  final String label;
  final bool tabularLabel;
  final Color? borderColor;
  final VoidCallback? onTap;

  const _HudPill({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
    this.iconColor,
    this.tabularLabel = false,
    this.borderColor,
  });

  @override
  Widget build(BuildContext context) {
    final tokens = context.cadence;
    final enabled = onTap != null;
    final fg = enabled ? tokens.videoHudForeground : tokens.videoHudSecondary;
    final baseStyle = CadenceTypography.labelCaption(tokens, color: fg);

    return Material(
      color: Colors.white10,
      shape: StadiumBorder(
        side: BorderSide(
            width: CadenceTokens.hairlineWidth,
            color: borderColor ?? tokens.videoHudBorder),
      ),
      child: InkWell(
        onTap: onTap,
        customBorder: const StadiumBorder(),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 14, color: iconColor ?? fg),
              const SizedBox(width: 5),
              Text(
                label,
                style: tabularLabel
                    ? CadenceTypography.tabular(baseStyle)
                    : baseStyle,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
