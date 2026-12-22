import '../../../core/protocol/ws_models.dart';
import '../../../core/sync/sync_session_controller.dart';
import '../../../theme/cadence_theme.dart';
import '../../../theme/material_compat.dart';

/// Z3 + Z4 synchronization overlays for `WatchPage`:
/// - `PartyBarrierHud`: Smart buffering barrier roll-call (`等待就绪 (x/y)`) + Force Start
/// - `DetachedCatchUpPill`: Amber catch-up pill in `HOST_ONLY` detached state
/// - `FloatingBubbleOverlay`: Top-right light danmaku / Duo whispers above subtitle safe zone
/// - `DuoPokeRippleOverlay`: Non-modal 750ms Warm Ember concentric ripple + toast
class PartyBarrierHud extends StatelessWidget {
  final BarrierProgress? progress;
  final List<RoomMemberPresence> members;
  final bool canForceStart;
  final int countdownSeconds;
  final VoidCallback onForceStart;

  const PartyBarrierHud({
    super.key,
    required this.progress,
    required this.members,
    required this.canForceStart,
    required this.countdownSeconds,
    required this.onForceStart,
  });

  @override
  Widget build(BuildContext context) {
    final tokens = context.cadence;
    final party = CadenceModePalette.partyRoom;
    final ready = progress?.readyCount ?? 0;
    final target = progress?.targetCount ?? 0;
    final waiting = progress?.waitingNicknames ?? const <String>[];

    final exempted = members
        .where(
          (m) =>
              m.isOnline &&
              (m.state == 'BACKGROUND' || m.state == 'DETACHED'),
        )
        .map((m) => m.nickname)
        .toList();

    final waitingSummary = waiting.isEmpty
        ? '同步缓冲对齐中...'
        : waiting.length <= 2
            ? '正在缓冲：${waiting.join('、')}'
            : '正在缓冲：${waiting.take(2).join('、')} 等 ${waiting.length} 人';

    final ratio = target > 0 ? (ready / target).clamp(0.08, 1.0) : 0.25;
    final safeCountdown = countdownSeconds.clamp(0, 10);

    return Container(
      key: const ValueKey('watch_party_barrier_hud'),
      constraints: const BoxConstraints(maxWidth: 680),
      decoration: BoxDecoration(
        color: tokens.overlayHudStrong,
        borderRadius: BorderRadius.circular(tokens.radiusControl),
        border: Border.all(color: party.accentBorder),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            child: Wrap(
              spacing: 10,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        valueColor: AlwaysStoppedAnimation<Color>(party.accent),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      '等待就绪 ($ready/$target)',
                      style: CadenceTypography.tabular(
                        CadenceTypography.bodyCompact(
                          tokens,
                          color: party.accentSoft,
                        ),
                      ),
                    ),
                  ],
                ),
                Text(
                  waitingSummary,
                  style: CadenceTypography.labelCaption(
                    tokens,
                    color: tokens.textPrimary,
                  ),
                ),
                if (exempted.isNotEmpty)
                  Text(
                    '（${exempted.take(2).join('、')}切后台/暂离免等）',
                    style: CadenceTypography.labelMicro(tokens),
                  ),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 7,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: tokens.surfaceInput,
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(color: tokens.borderSubtle),
                  ),
                  child: Text(
                    '${safeCountdown.toString().padLeft(2, '0')}s',
                    style: CadenceTypography.tabular(
                      CadenceTypography.labelMicro(
                        tokens,
                        color: tokens.textSecondary,
                      ),
                    ),
                  ),
                ),
                if (canForceStart)
                  FilledButton(
                    key: const ValueKey('watch_barrier_force_start_btn'),
                    style: FilledButton.styleFrom(
                      backgroundColor: party.accent,
                      foregroundColor: tokens.textOnAccent,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 6,
                      ),
                      minimumSize: const Size(0, 30),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    onPressed: onForceStart,
                    child: const Text('先开播'),
                  ),
              ],
            ),
          ),
          LinearProgressIndicator(
            value: ratio,
            minHeight: 2,
            backgroundColor: tokens.borderSubtle,
            valueColor: AlwaysStoppedAnimation<Color>(party.accentSoft),
          ),
        ],
      ),
    );
  }
}

/// High-visibility amber pill shown in Z4 when a member detaches locally
/// under `HOST_ONLY` mode, allowing 1-tap `RESYNC_ME` catch-up.
class DetachedCatchUpPill extends StatelessWidget {
  final Duration detachedDuration;
  final VoidCallback onResync;

  const DetachedCatchUpPill({
    super.key,
    required this.detachedDuration,
    required this.onResync,
  });

  @override
  Widget build(BuildContext context) {
    final tokens = context.cadence;
    final lagStr = CadenceTypography.formatDuration(detachedDuration);

    return Material(
      key: const ValueKey('watch_detached_catchup_pill'),
      color: tokens.semanticWarning,
      borderRadius: BorderRadius.circular(tokens.radiusPill),
      child: InkWell(
        onTap: onResync,
        borderRadius: BorderRadius.circular(tokens.radiusPill),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.bolt_rounded,
                size: 17,
                color: tokens.textOnAccent,
              ),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  '已暂离房间进度 · 落后 $lagStr · 点击一键追上大部队',
                  style: CadenceTypography.tabular(
                    CadenceTypography.bodyCompact(
                      tokens,
                      color: tokens.textOnAccent,
                    ).copyWith(fontWeight: FontWeight.w600),
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Top-right safe-zone floating bubbles (Z3).
/// Strictly capped to max 3 (Duo) or 4 (Party) items and constrained above
/// the bottom 22% subtitle safe band.
class FloatingBubbleOverlay extends StatelessWidget {
  final List<FloatingBubbleItem> bubbles;
  final SessionMode mode;

  const FloatingBubbleOverlay({
    super.key,
    required this.bubbles,
    required this.mode,
  });

  @override
  Widget build(BuildContext context) {
    if (bubbles.isEmpty) return const SizedBox.shrink();

    final tokens = context.cadence;
    final maxVisible = mode == SessionMode.duoPrivate ? 3 : 4;
    final visible = bubbles.length > maxVisible
        ? bubbles.sublist(bubbles.length - maxVisible)
        : bubbles;

    return IgnorePointer(
      child: ConstrainedBox(
        key: const ValueKey('watch_floating_bubbles_zone'),
        constraints: const BoxConstraints(maxWidth: 320),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: visible.map((item) {
            final color = mode == SessionMode.duoPrivate
                ? CadenceModePalette.duoPrivate.accent
                : CadenceTypography.memberColorFor(item.colorHex);
            return Container(
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
              decoration: BoxDecoration(
                color: tokens.overlayHud,
                borderRadius: BorderRadius.circular(tokens.radiusControl),
                border: Border.all(
                  color: mode == SessionMode.duoPrivate
                      ? CadenceModePalette.duoPrivate.accentBorder
                      : color.withValues(alpha: 0.45),
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(
                      color: color,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 7),
                  Flexible(
                    child: Text.rich(
                      TextSpan(
                        children: [
                          TextSpan(
                            text: '${item.senderNickname} ',
                            style: CadenceTypography.bodyCompact(
                              tokens,
                              color: color,
                            ).copyWith(fontWeight: FontWeight.w600),
                          ),
                          TextSpan(
                            text: item.content,
                            style: CadenceTypography.bodyCompact(
                              tokens,
                              color: tokens.textPrimary,
                            ),
                          ),
                        ],
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            );
          }).toList(),
        ),
      ),
    );
  }
}

/// Non-modal Warm Ember concentric ripple & edge glow for Private Duo `POKE`.
class DuoPokeRippleOverlay extends StatelessWidget {
  final Animation<double> progress;
  final String? toastText;

  const DuoPokeRippleOverlay({
    super.key,
    required this.progress,
    required this.toastText,
  });

  @override
  Widget build(BuildContext context) {
    final tokens = context.cadence;
    final duo = CadenceModePalette.duoPrivate;

    return IgnorePointer(
      child: AnimatedBuilder(
        animation: progress,
        builder: (context, _) {
          final v = progress.value;
          final showRipple = v > 0.0 && v < 1.0;
          final edgeAlpha = showRipple
              ? (0.12 * (1.0 - Curves.easeOut.transform(v))).clamp(0.0, 0.12)
              : 0.0;

          return Stack(
            children: [
              // Subtle Warm Ember screen-edge glow (max 12% opacity)
              if (edgeAlpha > 0.001)
                Positioned.fill(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      border: Border.all(
                        color: duo.accent.withValues(alpha: edgeAlpha * 2.2),
                        width: 3,
                      ),
                      gradient: RadialGradient(
                        radius: 1.15,
                        colors: [
                          Colors.transparent,
                          duo.accent.withValues(alpha: edgeAlpha),
                        ],
                        stops: const [0.76, 1.0],
                      ),
                    ),
                  ),
                ),

              // Two concentric ripples anchored near the top partner capsule
              if (showRipple)
                Positioned(
                  top: 26,
                  left: 112,
                  child: SizedBox(
                    width: 140,
                    height: 140,
                    child: CustomPaint(
                      key: const ValueKey('watch_duo_poke_ripple'),
                      painter: _PokeRipplePainter(
                        progress: Curves.easeOutQuart.transform(v),
                        primaryColor: duo.accent,
                        outerColor: duo.accentSoft,
                      ),
                    ),
                  ),
                ),

              // Single-line non-modal toast below top capsule
              if (toastText != null)
                Positioned(
                  top: 66,
                  left: 16,
                  child: Container(
                    key: const ValueKey('watch_duo_poke_toast'),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: tokens.overlayHudStrong,
                      borderRadius: BorderRadius.circular(tokens.radiusPill),
                      border: Border.all(color: duo.accentBorder),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.touch_app_rounded,
                          size: 14,
                          color: duo.accentSoft,
                        ),
                        const SizedBox(width: 6),
                        Text(
                          toastText!,
                          style: CadenceTypography.labelCaption(
                            tokens,
                            color: tokens.textPrimary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

class _PokeRipplePainter extends CustomPainter {
  final double progress;
  final Color primaryColor;
  final Color outerColor;

  const _PokeRipplePainter({
    required this.progress,
    required this.primaryColor,
    required this.outerColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final alpha1 = (0.55 * (1.0 - progress)).clamp(0.0, 0.55);
    final r1 = 18 + (size.width * 0.42 * progress);

    final paint1 = Paint()
      ..color = primaryColor.withValues(alpha: alpha1)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6;
    canvas.drawCircle(center, r1, paint1);

    final delayed = ((progress - 0.18) / 0.82).clamp(0.0, 1.0);
    if (delayed > 0) {
      final alpha2 = (0.45 * (1.0 - delayed)).clamp(0.0, 0.45);
      final r2 = 14 + (size.width * 0.36 * delayed);
      final paint2 = Paint()
        ..color = outerColor.withValues(alpha: alpha2)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2;
      canvas.drawCircle(center, r2, paint2);
    }
  }

  @override
  bool shouldRepaint(covariant _PokeRipplePainter oldDelegate) =>
      oldDelegate.progress != progress;
}

/// Non-blocking Party Room member roster popover showing Host & Timekeeper roles.
class PartyMembersDialog extends StatelessWidget {
  final SyncSessionController session;

  const PartyMembersDialog({
    super.key,
    required this.session,
  });

  @override
  Widget build(BuildContext context) {
    final tokens = context.cadence;
    final party = CadenceModePalette.partyRoom;
    final members = session.members;

    return AlertDialog(
      title: Row(
        children: [
          Icon(Icons.groups_rounded, size: 19, color: party.accent),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              '房间成员 (${members.where((m) => m.isOnline).length}/${members.length})',
              style: CadenceTypography.tabular(
                CadenceTypography.titleCard(tokens),
              ),
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 360, maxHeight: 340),
        child: members.isEmpty
            ? Text(
                '暂无在线成员列表，等待同步快照...',
                style: CadenceTypography.labelCaption(tokens),
              )
            : ListView.separated(
                shrinkWrap: true,
                itemCount: members.length,
                separatorBuilder: (_, __) => Divider(
                  height: 12,
                  color: tokens.borderSubtle,
                ),
                itemBuilder: (context, index) {
                  final m = members[index];
                  final color = CadenceTypography.memberColorFor(m.colorHex);
                  final isHost = m.deviceId == session.hostDeviceId ||
                      m.role == 'HOST';
                  final isTimekeeper = m.deviceId == session.timekeeperId;
                  return Row(
                    children: [
                      Container(
                        width: 28,
                        height: 28,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: color,
                          shape: BoxShape.circle,
                        ),
                        child: Text(
                          m.nickname.isNotEmpty
                              ? m.nickname.characters.first
                              : '友',
                          style: TextStyle(
                            color: tokens.textOnAccent,
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Wrap(
                              spacing: 6,
                              runSpacing: 4,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                Text(
                                  m.nickname,
                                  style: CadenceTypography.bodyCompact(tokens),
                                ),
                                if (isHost)
                                  _RoleTag(
                                    label: '房主',
                                    color: party.accent,
                                  ),
                                if (isTimekeeper)
                                  _RoleTag(
                                    label: 'Timekeeper',
                                    color: tokens.semanticInfo,
                                  ),
                              ],
                            ),
                            Text(
                              _memberStateText(m),
                              style: CadenceTypography.labelMicro(tokens),
                            ),
                          ],
                        ),
                      ),
                    ],
                  );
                },
              ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('关闭'),
        ),
      ],
    );
  }

  String _memberStateText(RoomMemberPresence m) {
    if (!m.isOnline) return '离线';
    return switch (m.state) {
      'BUFFERING' => '缓冲中…',
      'BACKGROUND' => '已切后台（免等）',
      'DETACHED' => '本地暂离',
      _ => '同步播放中',
    };
  }
}

class _RoleTag extends StatelessWidget {
  final String label;
  final Color color;

  const _RoleTag({required this.label, required this.color});

  @override
  Widget build(BuildContext context) {
    final tokens = context.cadence;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(tokens.radiusPill),
        border: Border.all(color: color.withValues(alpha: 0.4)),
      ),
      child: Text(
        label,
        style: CadenceTypography.labelMicro(tokens, color: color),
      ),
    );
  }
}
