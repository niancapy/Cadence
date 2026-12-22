import '../../../core/protocol/ws_models.dart';
import '../../../core/sync/sync_session_controller.dart';
import '../../../theme/cadence_theme.dart';
import '../../../theme/material_compat.dart';

/// Mode-adaptive top HUD bar layered directly over the black video canvas.
/// Uses crisp white controls on restrained translucent dark pills so legibility
/// stays high in both Light and Dark app themes.
class WatchTopHud extends StatelessWidget {
  final SyncSessionController session;
  final SharedMediaDescriptor? currentMedia;
  final String? displayControlMode;
  final int pokeCooldownSeconds;
  final bool bubblesHidden;
  final VoidCallback onBack;
  final VoidCallback onOpenHotPromote;
  final VoidCallback onOpenEpisodes;
  final VoidCallback onTriggerPoke;
  final VoidCallback onDetachToSolo;
  final VoidCallback onCopyCode;
  final VoidCallback onOpenMembers;
  final VoidCallback onToggleBubbles;
  final VoidCallback? onToggleControlMode;

  const WatchTopHud({
    super.key,
    required this.session,
    required this.currentMedia,
    this.displayControlMode,
    required this.pokeCooldownSeconds,
    required this.bubblesHidden,
    required this.onBack,
    required this.onOpenHotPromote,
    required this.onOpenEpisodes,
    required this.onTriggerPoke,
    required this.onDetachToSolo,
    required this.onCopyCode,
    required this.onOpenMembers,
    required this.onToggleBubbles,
    this.onToggleControlMode,
  });

  static const Color _hudDuoAccent = Color(0xFFF4B4C6);
  static const Color _hudPartyAccent = Color(0xFF90CAF9);
  static const Color _hudSuccess = Color(0xFF6DD58C);
  static const Color _hudWarning = Color(0xFFFFC145);

  @override
  Widget build(BuildContext context) {
    if (session.isSolo) return _buildSoloTopBar(context);
    if (session.isDuoPrivate) return _buildDuoTopBar(context);
    return _buildPartyTopBar(context);
  }

  Widget _buildSoloTopBar(BuildContext context) {
    final tokens = context.cadence;
    final title = currentMedia?.title ?? '单人本地影院';
    final ep = currentMedia?.episodeTitle ?? '';

    return Row(
      children: [
        _HudCircleButton(
          icon: Icons.arrow_back_rounded,
          tooltip: '返回首页',
          onTap: onBack,
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
            decoration: BoxDecoration(
              color: tokens.overlayHud,
              borderRadius: BorderRadius.circular(tokens.radiusPill),
              border: Border.all(color: tokens.videoHudBorder),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.person_outline_rounded,
                  size: 15,
                  color: tokens.videoHudSecondary,
                ),
                const SizedBox(width: 7),
                Flexible(
                  child: Text(
                    ep.isNotEmpty ? '$title · $ep' : title,
                    style: CadenceTypography.bodyCompact(
                      tokens,
                      color: tokens.videoHudForeground,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(width: 10),
        _HudCapsuleButton(
          key: const ValueKey('watch_episodes_btn'),
          icon: Icons.playlist_play_rounded,
          label: '选集',
          onTap: onOpenEpisodes,
        ),
        const SizedBox(width: 8),
        _HudCapsuleButton(
          key: const ValueKey('watch_hot_promote_btn'),
          icon: Icons.group_add_outlined,
          label: '拉人同看',
          onTap: onOpenHotPromote,
        ),
      ],
    );
  }

  Widget _buildDuoTopBar(BuildContext context) {
    final tokens = context.cadence;
    final partner = session.duoPartner;
    final code = session.activeCredentials?.inviteCode;
    final spaceTitle =
        session.spaceName.isNotEmpty ? session.spaceName : '私密双人空间';

    return Wrap(
      spacing: 8,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        _HudCircleButton(
          icon: Icons.arrow_back_rounded,
          tooltip: '返回首页',
          onTap: onBack,
        ),
        Container(
          key: const ValueKey('watch_duo_status_capsule'),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          decoration: BoxDecoration(
            color: tokens.overlayHud,
            borderRadius: BorderRadius.circular(tokens.radiusPill),
            border: Border.all(color: _hudDuoAccent.withValues(alpha: 0.55)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.favorite_rounded,
                  size: 14, color: _hudDuoAccent),
              const SizedBox(width: 6),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 160),
                child: Text(
                  spaceTitle,
                  style: CadenceTypography.bodyCompact(
                    tokens,
                    color: tokens.videoHudForeground,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (partner != null) ...[
                const SizedBox(width: 8),
                Container(
                  key: const ValueKey('watch_duo_lock_badge'),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 7,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: _hudDuoAccent.withValues(alpha: 0.2),
                    borderRadius: BorderRadius.circular(tokens.radiusPill),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        Icons.lock_rounded,
                        size: 11,
                        color: _hudDuoAccent,
                      ),
                      const SizedBox(width: 3),
                      Text(
                        '2/2',
                        style: CadenceTypography.tabular(
                          CadenceTypography.labelMicro(
                            tokens,
                            color: _hudDuoAccent,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
        if (partner != null)
          _PartnerPresencePill(partner: partner)
        else if (code != null && code.isNotEmpty)
          _HudCapsuleButton(
            key: const ValueKey('watch_duo_copy_code_btn'),
            icon: Icons.copy_rounded,
            iconColor: _hudDuoAccent,
            label: '配对码 ${CadenceTypography.formatRoomCode(code)}',
            tabularLabel: true,
            borderColor: _hudDuoAccent.withValues(alpha: 0.55),
            onTap: onCopyCode,
          )
        else
          const _HudStaticChip(label: '等待伴侣进房…'),
        _HudCapsuleButton(
          key: const ValueKey('watch_duo_poke_btn'),
          icon: Icons.touch_app_rounded,
          iconColor: _hudDuoAccent,
          label: pokeCooldownSeconds > 0
              ? '戳一戳 (${pokeCooldownSeconds}s)'
              : '戳一戳',
          tabularLabel: pokeCooldownSeconds > 0,
          borderColor: _hudDuoAccent.withValues(alpha: 0.55),
          backgroundColor: _hudDuoAccent.withValues(alpha: 0.16),
          onTap: pokeCooldownSeconds > 0 ? null : onTriggerPoke,
        ),
        _HudCapsuleButton(
          key: const ValueKey('watch_episodes_btn'),
          icon: Icons.playlist_play_rounded,
          label: '选集',
          onTap: onOpenEpisodes,
        ),
        _HudCapsuleButton(
          key: const ValueKey('watch_detach_solo_btn'),
          icon: Icons.logout_rounded,
          label: '退回独看',
          onTap: onDetachToSolo,
        ),
      ],
    );
  }

  Widget _buildPartyTopBar(BuildContext context) {
    final tokens = context.cadence;
    final onlineMembers = session.members.where((m) => m.isOnline).toList();
    final visibleAvatars = onlineMembers.take(5).toList();
    final overflowCount = onlineMembers.length - visibleAvatars.length;
    final code = session.activeCredentials?.inviteCode;
    final roomTitle =
        session.spaceName.isNotEmpty ? session.spaceName : '好友多人放映厅';

    return Wrap(
      spacing: 8,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        _HudCircleButton(
          icon: Icons.arrow_back_rounded,
          tooltip: '返回首页',
          onTap: onBack,
        ),
        InkWell(
          key: const ValueKey('watch_party_roster_pill'),
          onTap: onOpenMembers,
          borderRadius: BorderRadius.circular(tokens.radiusPill),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            decoration: BoxDecoration(
              color: tokens.overlayHud,
              borderRadius: BorderRadius.circular(tokens.radiusPill),
              border: Border.all(
                color: _hudPartyAccent.withValues(alpha: 0.5),
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  session.isRoomLocked
                      ? Icons.lock_rounded
                      : Icons.groups_rounded,
                  size: 15,
                  color: session.isRoomLocked ? _hudWarning : _hudPartyAccent,
                ),
                const SizedBox(width: 6),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 140),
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
                  '(${onlineMembers.length}人)',
                  style: CadenceTypography.tabular(
                    CadenceTypography.labelCaption(
                      tokens,
                      color: _hudPartyAccent,
                    ),
                  ),
                ),
                if (visibleAvatars.isNotEmpty) ...[
                  const SizedBox(width: 8),
                  _AvatarCluster(
                    members: visibleAvatars,
                    overflowCount: overflowCount,
                  ),
                ],
              ],
            ),
          ),
        ),
        if (code != null && code.isNotEmpty && !session.isRoomLocked)
          _HudCapsuleButton(
            key: const ValueKey('watch_party_copy_code_btn'),
            icon: Icons.copy_rounded,
            iconColor: _hudPartyAccent,
            label: '码 ${CadenceTypography.formatRoomCode(code)}',
            tabularLabel: true,
            borderColor: _hudPartyAccent.withValues(alpha: 0.5),
            onTap: onCopyCode,
          ),
        Builder(
          builder: (context) {
            final effectiveMode = displayControlMode ?? session.controlMode;
            final isHostOnly = effectiveMode == 'HOST_ONLY';
            return _HudCapsuleButton(
              key: const ValueKey('watch_party_control_mode_btn'),
              icon: isHostOnly ? Icons.shield_rounded : Icons.sync_alt_rounded,
              iconColor: isHostOnly ? _hudWarning : _hudPartyAccent,
              label: isHostOnly ? '房主控场' : '自由协同',
              onTap: session.isHost
                  ? (onToggleControlMode ?? session.toggleControlMode)
                  : null,
            );
          },
        ),
        if (session.isHost)
          _HudCapsuleButton(
            key: const ValueKey('watch_party_lock_btn'),
            icon: session.isRoomLocked
                ? Icons.lock_rounded
                : Icons.lock_open_rounded,
            iconColor:
                session.isRoomLocked ? _hudWarning : tokens.videoHudSecondary,
            label: session.isRoomLocked ? '已锁房' : '锁房',
            borderColor: session.isRoomLocked
                ? _hudWarning.withValues(alpha: 0.6)
                : tokens.videoHudBorder,
            onTap: session.toggleRoomLock,
          ),
        _HudCapsuleButton(
          key: const ValueKey('watch_toggle_bubbles_btn'),
          icon: bubblesHidden
              ? Icons.comments_disabled_rounded
              : Icons.chat_bubble_outline_rounded,
          label: bubblesHidden ? '弹幕已关' : '弹幕',
          onTap: onToggleBubbles,
        ),
        _HudCapsuleButton(
          key: const ValueKey('watch_episodes_btn'),
          icon: Icons.playlist_play_rounded,
          label: '选集',
          onTap: onOpenEpisodes,
        ),
        _HudCapsuleButton(
          key: const ValueKey('watch_detach_solo_btn'),
          icon: Icons.logout_rounded,
          label: '退回独看',
          onTap: onDetachToSolo,
        ),
      ],
    );
  }
}

class _PartnerPresencePill extends StatelessWidget {
  final RoomMemberPresence partner;

  const _PartnerPresencePill({required this.partner});

  @override
  Widget build(BuildContext context) {
    final tokens = context.cadence;
    final (dotColor, label, hollow) = _presenceVisual();

    return Container(
      key: const ValueKey('watch_duo_partner_presence'),
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
      decoration: BoxDecoration(
        color: tokens.overlayHud,
        borderRadius: BorderRadius.circular(tokens.radiusPill),
        border: Border.all(color: tokens.videoHudBorder),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(
              color: hollow ? Colors.transparent : dotColor,
              shape: BoxShape.circle,
              border: hollow ? Border.all(color: dotColor, width: 1.5) : null,
            ),
          ),
          const SizedBox(width: 7),
          Text(
            '${partner.nickname} · $label',
            style: CadenceTypography.labelCaption(
              tokens,
              color: tokens.videoHudForeground,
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
      'BACKGROUND' => (Colors.white54, '已切后台', true),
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
    const double avatarSize = 24;
    const double step = 19;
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
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            decoration: BoxDecoration(
              color: Colors.white12,
              borderRadius: BorderRadius.circular(tokens.radiusPill),
              border: Border.all(color: tokens.videoHudBorder),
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
      width: 24,
      height: 24,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Container(
            width: 24,
            height: 24,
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
                fontSize: 10.5,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          Positioned(
            right: -1,
            bottom: -1,
            child: Container(
              width: 7,
              height: 7,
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

class _HudCircleButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  const _HudCircleButton({
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final tokens = context.cadence;
    return Tooltip(
      message: tooltip,
      child: Material(
        color: tokens.overlayHud,
        shape: CircleBorder(side: BorderSide(color: tokens.videoHudBorder)),
        child: InkWell(
          onTap: onTap,
          customBorder: const CircleBorder(),
          child: SizedBox(
            width: 34,
            height: 34,
            child: Icon(icon, size: 18, color: tokens.videoHudForeground),
          ),
        ),
      ),
    );
  }
}

class _HudCapsuleButton extends StatelessWidget {
  final IconData icon;
  final Color? iconColor;
  final String label;
  final bool tabularLabel;
  final Color? borderColor;
  final Color? backgroundColor;
  final VoidCallback? onTap;

  const _HudCapsuleButton({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
    this.iconColor,
    this.tabularLabel = false,
    this.borderColor,
    this.backgroundColor,
  });

  @override
  Widget build(BuildContext context) {
    final tokens = context.cadence;
    final enabled = onTap != null;
    final fg = enabled ? tokens.videoHudForeground : tokens.videoHudSecondary;
    final baseStyle = CadenceTypography.labelCaption(tokens, color: fg);

    return Material(
      color: backgroundColor ?? tokens.overlayHud,
      shape: StadiumBorder(
        side: BorderSide(color: borderColor ?? tokens.videoHudBorder),
      ),
      child: InkWell(
        onTap: onTap,
        customBorder: const StadiumBorder(),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 15, color: iconColor ?? fg),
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

class _HudStaticChip extends StatelessWidget {
  final String label;

  const _HudStaticChip({required this.label});

  @override
  Widget build(BuildContext context) {
    final tokens = context.cadence;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
      decoration: BoxDecoration(
        color: tokens.overlayHud,
        borderRadius: BorderRadius.circular(tokens.radiusPill),
        border: Border.all(color: tokens.videoHudBorder),
      ),
      child: Text(
        label,
        style: CadenceTypography.labelCaption(
          tokens,
          color: tokens.videoHudSecondary,
        ),
      ),
    );
  }
}
