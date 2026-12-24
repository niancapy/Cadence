import '../../../core/protocol/ws_models.dart';
import '../../../core/sync/sync_session_controller.dart';
import '../../../theme/cadence_theme.dart';
import '../../../theme/material_compat.dart';
import '../../plugins/plugin_hub_controller.dart';

/// Z3 + Z4 synchronization overlays for `WatchPage`.
/// Translucent video pills stay white-on-dark for legibility over video frames;
/// Cards & Dialogs adapt cleanly to Light and Dark Material 3 surfaces.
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

  static const Color _hudPartyAccent = Color(0xFF9ACBE0);

  @override
  Widget build(BuildContext context) {
    final tokens = context.cadence;
    final ready = progress?.readyCount ?? 0;
    final target = progress?.targetCount ?? 0;
    final waiting = progress?.waitingNicknames ?? const <String>[];

    final exempted = members
        .where(
          (m) =>
              m.isOnline && (m.state == 'BACKGROUND' || m.state == 'DETACHED'),
        )
        .map((m) => m.nickname)
        .toList();

    final waitingSummary = waiting.isEmpty
        ? '同步缓冲中…'
        : waiting.length <= 2
            ? '正在缓冲：${waiting.join('、')}'
            : '正在缓冲：${waiting.take(2).join('、')} 等 ${waiting.length} 人';

    final ratio = target > 0 ? (ready / target).clamp(0.08, 1.0) : 0.25;
    final safeCountdown = countdownSeconds.clamp(0, 10);

    return Container(
      key: const ValueKey('watch_party_barrier_hud'),
      constraints: const BoxConstraints(maxWidth: 660),
      decoration: BoxDecoration(
        color: tokens.overlayHudStrong,
        borderRadius: BorderRadius.circular(tokens.radiusControl),
        border: Border.all(color: _hudPartyAccent.withValues(alpha: 0.42)),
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
                    const SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        valueColor:
                            AlwaysStoppedAnimation<Color>(_hudPartyAccent),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      '等待就绪 ($ready/$target)',
                      style: CadenceTypography.tabular(
                        CadenceTypography.bodyCompact(
                          tokens,
                          color: _hudPartyAccent,
                        ),
                      ),
                    ),
                  ],
                ),
                Text(
                  waitingSummary,
                  style: CadenceTypography.labelCaption(
                    tokens,
                    color: tokens.videoHudForeground,
                  ),
                ),
                if (exempted.isNotEmpty)
                  Text(
                    '（${exempted.take(2).join('、')}已切后台免等）',
                    style: CadenceTypography.labelMicro(
                      tokens,
                      color: tokens.videoHudSecondary,
                    ),
                  ),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 7,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.white12,
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    '${safeCountdown.toString().padLeft(2, '0')}s',
                    style: CadenceTypography.tabular(
                      CadenceTypography.labelMicro(
                        tokens,
                        color: tokens.videoHudForeground,
                      ),
                    ),
                  ),
                ),
                if (canForceStart)
                  FilledButton(
                    key: const ValueKey('watch_barrier_force_start_btn'),
                    style: FilledButton.styleFrom(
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
            backgroundColor: Colors.white12,
            valueColor: const AlwaysStoppedAnimation<Color>(_hudPartyAccent),
          ),
        ],
      ),
    );
  }
}

/// Amber catch-up pill shown in Z4 when locally detached under host control.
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
    const pillBg = Color(0xFFFFB74D);
    const pillFg = Color(0xFF1A1200);

    return Material(
      key: const ValueKey('watch_detached_catchup_pill'),
      color: pillBg,
      borderRadius: BorderRadius.circular(tokens.radiusPill),
      child: InkWell(
        onTap: onResync,
        borderRadius: BorderRadius.circular(tokens.radiusPill),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.bolt_rounded, size: 17, color: pillFg),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  '已暂离房间进度 · 落后 $lagStr · 点击一键追平',
                  style: CadenceTypography.tabular(
                    CadenceTypography.bodyCompact(
                      tokens,
                      color: pillFg,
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
/// Strictly capped to max 3 (Duo) or 4 (Party) items above the bottom 22% band.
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
                ? const Color(0xFFEBA8B7)
                : CadenceTypography.memberColorFor(item.colorHex);
            return Container(
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
              decoration: BoxDecoration(
                color: tokens.overlayHud,
                borderRadius: BorderRadius.circular(tokens.radiusControl),
                border: Border.all(color: color.withValues(alpha: 0.4)),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 7,
                    height: 7,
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
                              color: tokens.videoHudForeground,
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

/// Non-modal gentle concentric ripple & toast for Private Duo poke.
class DuoPokeRippleOverlay extends StatelessWidget {
  final Animation<double> progress;
  final String? toastText;

  const DuoPokeRippleOverlay({
    super.key,
    required this.progress,
    required this.toastText,
  });

  static const Color _pokePrimary = Color(0xFFEBA8B7);
  static const Color _pokeOuter = Color(0xFFFFD8E4);

  @override
  Widget build(BuildContext context) {
    final tokens = context.cadence;

    return IgnorePointer(
      child: AnimatedBuilder(
        animation: progress,
        builder: (context, _) {
          final v = progress.value;
          final showRipple = v > 0.0 && v < 1.0;

          return Stack(
            children: [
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
                        primaryColor: _pokePrimary,
                        outerColor: _pokeOuter,
                      ),
                    ),
                  ),
                ),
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
                      border: Border.all(
                        color: _pokePrimary.withValues(alpha: 0.5),
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(
                          Icons.touch_app_rounded,
                          size: 14,
                          color: _pokePrimary,
                        ),
                        const SizedBox(width: 6),
                        Text(
                          toastText!,
                          style: CadenceTypography.labelCaption(
                            tokens,
                            color: tokens.videoHudForeground,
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

/// Clean Party Room member roster dialog adapting to Light & Dark themes.
class PartyMembersDialog extends StatelessWidget {
  final SyncSessionController session;

  const PartyMembersDialog({
    super.key,
    required this.session,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final members = session.members;

    return AlertDialog(
      title: Text(
        '房间成员 (${members.where((m) => m.isOnline).length}/${members.length})',
        style: CadenceTypography.tabular(
          theme.textTheme.titleLarge ?? const TextStyle(),
        ),
      ),
      content: SizedBox(
        width: 340,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 340),
          child: members.isEmpty
              ? Text(
                  '等待成员加入…',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                )
              : SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (int index = 0; index < members.length; index++) ...[
                        if (index > 0) const Divider(height: 1),
                        Builder(
                          builder: (context) {
                            final m = members[index];
                            final color =
                                CadenceTypography.memberColorFor(m.colorHex);
                            final fg = color.computeLuminance() > 0.45
                                ? Colors.black87
                                : Colors.white;
                            final isHost =
                                m.deviceId == session.ownerId ||
                                    m.role == 'HOST';
                            final isPresenter = session.presenterId.isNotEmpty &&
                                m.deviceId == session.presenterId;
                            final isTimekeeper =
                                m.deviceId == session.timekeeperId;
                            return ListTile(
                              contentPadding: EdgeInsets.zero,
                              leading: CircleAvatar(
                                radius: 16,
                                backgroundColor: color,
                                foregroundColor: fg,
                                child: Text(
                                  m.nickname.isNotEmpty
                                      ? m.nickname.characters.first
                                      : '友',
                                  style: const TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                              title: Wrap(
                                spacing: 6,
                                runSpacing: 4,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  Text(m.nickname),
                                  if (isHost)
                                    _RoleTag(
                                      label: '房主',
                                      background: colorScheme.primaryContainer,
                                      foreground:
                                          colorScheme.onPrimaryContainer,
                                    ),
                                  if (isPresenter)
                                    _RoleTag(
                                      label: '主持人',
                                      background:
                                          colorScheme.secondaryContainer,
                                      foreground:
                                          colorScheme.onSecondaryContainer,
                                    ),
                                  if (isTimekeeper)
                                    _RoleTag(
                                      label: '时间基准',
                                      background:
                                          colorScheme.surfaceContainerHigh,
                                      foreground:
                                          colorScheme.onSurfaceVariant,
                                    ),
                                ],
                              ),
                              subtitle: Text(_memberStateText(m)),
                            );
                          },
                        ),
                      ],
                    ],
                  ),
                ),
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
      'BACKGROUND' => '后台运行',
      'DETACHED' => '本地暂离',
      _ => '同步播放中',
    };
  }
}

class _RoleTag extends StatelessWidget {
  final String label;
  final Color background;
  final Color foreground;

  const _RoleTag({
    required this.label,
    required this.background,
    required this.foreground,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        label,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
              color: foreground,
              fontWeight: FontWeight.w600,
            ),
      ),
    );
  }
}

/// Restrained video overlay indicator for double-tap seek, volume, brightness,
/// and speed feedback.
class CinemaGestureIndicator extends StatelessWidget {
  final IconData icon;
  final String label;
  final double? progress;

  const CinemaGestureIndicator({
    super.key,
    required this.icon,
    required this.label,
    this.progress,
  });

  @override
  Widget build(BuildContext context) {
    final tokens = context.cadence;
    final hasProgress = progress != null;
    return IgnorePointer(
      child: Container(
        key: const ValueKey('watch_gesture_indicator'),
        padding: EdgeInsets.symmetric(
          horizontal: 16,
          vertical: hasProgress ? 11 : 10,
        ),
        decoration: BoxDecoration(
          color: tokens.overlayHudStrong,
          borderRadius: BorderRadius.circular(
            hasProgress ? tokens.radiusControl : tokens.radiusPill,
          ),
          border: Border.all(color: tokens.videoHudBorder),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 19, color: tokens.videoHudForeground),
                const SizedBox(width: 8),
                Text(
                  label,
                  style: CadenceTypography.tabular(
                    CadenceTypography.bodyCompact(
                      tokens,
                      color: tokens.videoHudForeground,
                    ).copyWith(fontWeight: FontWeight.w600),
                  ),
                ),
              ],
            ),
            if (hasProgress) ...[
              const SizedBox(height: 8),
              SizedBox(
                width: 132,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(tokens.radiusPill),
                  child: LinearProgressIndicator(
                    value: progress!.clamp(0.0, 1.0),
                    minHeight: 3,
                    backgroundColor: Colors.white24,
                    valueColor: const AlwaysStoppedAnimation<Color>(
                      Colors.white,
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Top-center pill shown while holding the video surface for 2.0x boost.
class LongPressSpeedPill extends StatelessWidget {
  final double speed;

  const LongPressSpeedPill({
    super.key,
    this.speed = 2.0,
  });

  @override
  Widget build(BuildContext context) {
    final tokens = context.cadence;
    return IgnorePointer(
      child: Container(
        key: const ValueKey('watch_long_press_speed_pill'),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
        decoration: BoxDecoration(
          color: tokens.overlayHudStrong,
          borderRadius: BorderRadius.circular(tokens.radiusPill),
          border: Border.all(color: tokens.videoHudBorder),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.fast_forward_rounded,
              size: 16,
              color: tokens.videoHudForeground,
            ),
            const SizedBox(width: 6),
            Text(
              '${speed.toStringAsFixed(1)}× 倍速快放中',
              style: CadenceTypography.tabular(
                CadenceTypography.labelCaption(
                  tokens,
                  color: tokens.videoHudForeground,
                ).copyWith(fontWeight: FontWeight.w600),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Restrained left-edge screen-lock / unlock floating control over video.
class WatchScreenLockOverlay extends StatelessWidget {
  final bool locked;
  final bool visible;
  final VoidCallback onToggleLock;

  const WatchScreenLockOverlay({
    super.key,
    required this.locked,
    required this.visible,
    required this.onToggleLock,
  });

  @override
  Widget build(BuildContext context) {
    final tokens = context.cadence;
    return AnimatedOpacity(
      opacity: visible ? 1.0 : 0.0,
      duration: CadenceTokens.modeTransitionDuration,
      curve: CadenceTokens.modeTransitionCurve,
      child: IgnorePointer(
        ignoring: !visible,
        child: Tooltip(
          message: locked ? '解锁屏幕' : '锁定屏幕防误触',
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              key: ValueKey(locked ? 'watch_unlock_btn' : 'watch_lock_btn'),
              onTap: onToggleLock,
              customBorder: const CircleBorder(),
              child: SizedBox(
                width: 48,
                height: 48,
                child: Center(
                  child: Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: locked
                          ? tokens.overlayHudStrong
                          : tokens.overlayHud,
                      shape: BoxShape.circle,
                      border: Border.all(color: tokens.videoHudBorder),
                    ),
                    child: Icon(
                      locked ? Icons.lock_rounded : Icons.lock_open_rounded,
                      size: 19,
                      color: tokens.videoHudForeground,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Mobile horizontal drag seek preview bar over video frames.
class HorizontalDragSeekPreview extends StatelessWidget {
  final Duration targetPosition;
  final Duration totalDuration;
  final int deltaSeconds;

  const HorizontalDragSeekPreview({
    super.key,
    required this.targetPosition,
    required this.totalDuration,
    required this.deltaSeconds,
  });

  @override
  Widget build(BuildContext context) {
    final tokens = context.cadence;
    final sign = deltaSeconds >= 0 ? '+' : '-';
    final absDelta = Duration(seconds: deltaSeconds.abs());
    final ratio = totalDuration.inMilliseconds > 0
        ? (targetPosition.inMilliseconds / totalDuration.inMilliseconds)
            .clamp(0.0, 1.0)
        : 0.0;

    return IgnorePointer(
      child: Container(
        key: const ValueKey('watch_drag_seek_preview'),
        width: 236,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        decoration: BoxDecoration(
          color: tokens.overlayHudStrong,
          borderRadius: BorderRadius.circular(tokens.radiusControl),
          border: Border.all(color: tokens.videoHudBorder),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(
                  deltaSeconds >= 0
                      ? Icons.fast_forward_rounded
                      : Icons.fast_rewind_rounded,
                  size: 18,
                  color: tokens.videoHudForeground,
                ),
                const SizedBox(width: 6),
                Text(
                  '$sign${CadenceTypography.formatDuration(absDelta)}',
                  style: CadenceTypography.tabular(
                    CadenceTypography.bodyCompact(
                      tokens,
                      color: tokens.videoHudForeground,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              '${CadenceTypography.formatDuration(targetPosition)} / ${CadenceTypography.formatDuration(totalDuration)}',
              style: CadenceTypography.tabular(
                CadenceTypography.labelCaption(
                  tokens,
                  color: tokens.videoHudSecondary,
                ),
              ),
            ),
            const SizedBox(height: 8),
            ClipRRect(
              borderRadius: BorderRadius.circular(tokens.radiusPill),
              child: LinearProgressIndicator(
                value: ratio,
                minHeight: 3,
                backgroundColor: Colors.white24,
                valueColor: const AlwaysStoppedAnimation<Color>(Colors.white),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Z4 non-blocking weak-network reconnect micro-pill over video.
class ReconnectStatusPill extends StatelessWidget {
  final String message;

  const ReconnectStatusPill({
    super.key,
    required this.message,
  });

  static const Color _hudWarning = Color(0xFFFFC145);

  @override
  Widget build(BuildContext context) {
    final tokens = context.cadence;
    return IgnorePointer(
      child: Container(
        key: const ValueKey('watch_reconnect_pill'),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: tokens.overlayHudStrong,
          borderRadius: BorderRadius.circular(tokens.radiusPill),
          border: Border.all(color: _hudWarning.withValues(alpha: 0.55)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(
              width: 12,
              height: 12,
              child: CircularProgressIndicator(
                strokeWidth: 1.8,
                color: _hudWarning,
              ),
            ),
            const SizedBox(width: 7),
            Text(
              message,
              style: CadenceTypography.labelCaption(
                tokens,
                color: _hudWarning,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Restrained cinema buffering capsule positioned above the subtitle safe zone.
/// Non-interactive during normal buffering; exposes an in-place retry action
/// when stalled (`>= 5s`) without ever tearing down the underlying Video node.
class VideoBufferingIndicator extends StatelessWidget {
  final double bufferingPercentage;
  final bool isStalled;
  final bool retrying;
  final VoidCallback? onRetry;

  const VideoBufferingIndicator({
    super.key,
    required this.bufferingPercentage,
    required this.isStalled,
    this.retrying = false,
    this.onRetry,
  });

  static const Color _stalledAccent = Color(0xFFFFC145);

  @override
  Widget build(BuildContext context) {
    final tokens = context.cadence;
    final pct = bufferingPercentage.isFinite
        ? bufferingPercentage.clamp(0.0, 100.0).round()
        : 0;
    final showPercent = pct > 0 && pct < 100;
    final label = retrying
        ? '正在重试播放…'
        : isStalled
            ? (showPercent ? '缓冲较慢 $pct%' : '缓冲较慢…')
            : (showPercent ? '缓冲中 $pct%' : '缓冲中…');
    final interactive = isStalled && onRetry != null;

    final pill = Container(
      key: const ValueKey('watch_buffering_indicator'),
      padding: EdgeInsets.fromLTRB(
        14,
        interactive ? 6 : 8,
        interactive ? 8 : 14,
        interactive ? 6 : 8,
      ),
      decoration: BoxDecoration(
        color: tokens.overlayHudStrong,
        borderRadius: BorderRadius.circular(tokens.radiusPill),
        border: Border.all(
          color: isStalled
              ? _stalledAccent.withValues(alpha: 0.55)
              : tokens.videoHudBorder,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.28),
            blurRadius: 14,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: 14,
            height: 14,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              valueColor: AlwaysStoppedAnimation<Color>(
                isStalled ? _stalledAccent : tokens.videoHudForeground,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: CadenceTypography.tabular(
                CadenceTypography.labelCaption(
                  tokens,
                  color: tokens.videoHudForeground,
                ).copyWith(fontWeight: FontWeight.w500),
              ),
            ),
          ),
          if (interactive) ...[
            const SizedBox(width: 10),
            FilledButton.tonalIcon(
              key: const ValueKey('watch_buffering_retry_btn'),
              onPressed: retrying ? null : onRetry,
              style: FilledButton.styleFrom(
                backgroundColor: Colors.white.withValues(alpha: 0.16),
                foregroundColor: Colors.white,
                disabledBackgroundColor: Colors.white.withValues(alpha: 0.08),
                disabledForegroundColor: Colors.white54,
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 4,
                ),
                minimumSize: const Size(0, 30),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              icon: const Icon(Icons.refresh_rounded, size: 15),
              label: const Text('重试'),
            ),
          ],
        ],
      ),
    );

    if (!interactive) {
      return IgnorePointer(child: pill);
    }
    return pill;
  }
}

/// Subtle bottom-right pill surfaced once the next episode on the same line
/// has been prefetched in memory, offering one-tap instant handoff.
class WatchNextEpisodeReadyPill extends StatelessWidget {
  final String episodeTitle;
  final VoidCallback onPlayNext;
  final VoidCallback onDismiss;

  const WatchNextEpisodeReadyPill({
    super.key,
    required this.episodeTitle,
    required this.onPlayNext,
    required this.onDismiss,
  });

  @override
  Widget build(BuildContext context) {
    final tokens = context.cadence;
    final label =
        episodeTitle.trim().isEmpty ? '下一集已就绪' : '下一集已就绪 · ${episodeTitle.trim()}';

    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 300),
      child: Material(
        key: const ValueKey('watch_next_episode_ready_pill'),
        color: tokens.overlayHudStrong,
        shape: StadiumBorder(
          side: BorderSide(color: tokens.videoHudBorder),
        ),
        clipBehavior: Clip.antiAlias,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: InkWell(
                key: const ValueKey('watch_next_episode_play_btn'),
                onTap: onPlayNext,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        Icons.skip_next_rounded,
                        size: 16,
                        color: Colors.white,
                      ),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: CadenceTypography.labelCaption(
                            tokens,
                            color: tokens.videoHudForeground,
                          ).copyWith(fontWeight: FontWeight.w500),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            IconButton(
              key: const ValueKey('watch_next_episode_dismiss_btn'),
              tooltip: '关闭提示',
              constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
              padding: const EdgeInsets.only(right: 4),
              visualDensity: VisualDensity.compact,
              onPressed: onDismiss,
              icon: Icon(
                Icons.close_rounded,
                size: 15,
                color: tokens.videoHudSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Z6 3-step loading card for missing plugin alignment & stream resolve.
class PluginAlignLoadingOverlay extends StatelessWidget {
  final MediaResolveState state;
  final bool isSolo;
  final VoidCallback onCancel;

  const PluginAlignLoadingOverlay({
    super.key,
    required this.state,
    required this.isSolo,
    required this.onCancel,
  });

  static const _steps = [
    '1. 校验媒体扩展',
    '2. 自动拉取安装',
    '3. 解析播放地址',
  ];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final tokens = context.cadence;
    final activeStep = state.stepIndex;

    return SafeArea(
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 400),
            child: Card(
              key: const ValueKey('watch_plugin_align_overlay'),
              elevation: 4,
              color: tokens.surfaceElevated,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(tokens.radiusSheet),
                side: BorderSide(color: colorScheme.outlineVariant),
              ),
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: colorScheme.primary,
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            state.isMissingPluginAlignment
                                ? '正在准备所需扩展'
                                : '正在解析播放地址',
                            style: theme.textTheme.titleMedium,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Text(
                      state.message ?? '请稍候…',
                      style: theme.textTheme.bodySmall,
                    ),
                    const SizedBox(height: 16),
                    for (int i = 0; i < _steps.length; i++)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Row(
                          children: [
                            Icon(
                              i < activeStep
                                  ? Icons.check_circle_rounded
                                  : i == activeStep
                                      ? Icons.radio_button_checked_rounded
                                      : Icons.radio_button_unchecked_rounded,
                              size: 16,
                              color: i < activeStep
                                  ? tokens.semanticSuccess
                                  : i == activeStep
                                      ? colorScheme.primary
                                      : colorScheme.outline,
                            ),
                            const SizedBox(width: 8),
                            Text(
                              _steps[i],
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: i <= activeStep
                                    ? colorScheme.onSurface
                                    : colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                    const SizedBox(height: 8),
                    Align(
                      alignment: Alignment.centerRight,
                      child: TextButton(
                        onPressed: onCancel,
                        child: Text(isSolo ? '取消' : '退出同看'),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Z6 parse/install failure card adapting seamlessly to Light & Dark themes.
class MediaResolveErrorOverlay extends StatelessWidget {
  final String message;
  final bool isSolo;
  final VoidCallback onRetry;
  final VoidCallback onFallback;

  const MediaResolveErrorOverlay({
    super.key,
    required this.message,
    required this.isSolo,
    required this.onRetry,
    required this.onFallback,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final tokens = context.cadence;
    return SafeArea(
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 400),
            child: Card(
              key: const ValueKey('watch_media_error_overlay'),
              elevation: 4,
              color: tokens.surfaceElevated,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(tokens.radiusSheet),
                side: BorderSide(color: colorScheme.outlineVariant),
              ),
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(
                          Icons.error_outline_rounded,
                          size: 20,
                          color: colorScheme.error,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            '媒体解析失败',
                            style: theme.textTheme.titleMedium,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Text(message, style: theme.textTheme.bodyMedium),
                    const SizedBox(height: 20),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        OutlinedButton(
                          onPressed: onFallback,
                          child: Text(isSolo ? '返回' : '退出同看'),
                        ),
                        const SizedBox(width: 10),
                        FilledButton.icon(
                          key: const ValueKey('watch_media_retry_btn'),
                          onPressed: onRetry,
                          icon: const Icon(Icons.refresh_rounded, size: 17),
                          label: const Text('重试'),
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
    );
  }
}

/// Ultra-minimal centered empty-room guide:
/// 1 soft icon + 1 short headline + primary media CTAs ("选择影片" / "选择漫画").
class WatchEmptyMediaGuide extends StatelessWidget {
  final SessionMode mode;
  final bool canControl;
  final VoidCallback onOpenEpisodes;
  final VoidCallback? onOpenPluginSearch;
  final VoidCallback? onOpenComicPicker;

  const WatchEmptyMediaGuide({
    super.key,
    required this.mode,
    required this.canControl,
    required this.onOpenEpisodes,
    this.onOpenPluginSearch,
    this.onOpenComicPicker,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final tokens = context.cadence;
    final palette = tokens.modePalette;
    final supportsComicChoice = onOpenComicPicker != null;
    final headline = canControl
        ? (supportsComicChoice ? '选择影视或漫画开始' : '选择影片开始观看')
        : (supportsComicChoice ? '等待主持人选择内容' : '等待主持人选择影片');

    final isShort = MediaQuery.sizeOf(context).height < 460;

    return SingleChildScrollView(
      padding: EdgeInsets.symmetric(
        horizontal: 20,
        vertical: isShort ? 10 : 16,
      ),
      child: ConstrainedBox(
        key: const ValueKey('watch_empty_media_guide'),
        constraints: const BoxConstraints(maxWidth: 340),
        child: Card(
          elevation: 4,
          color: tokens.surfaceElevated,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(tokens.radiusSheet),
            side: BorderSide(color: colorScheme.outlineVariant),
          ),
          child: Padding(
            padding: EdgeInsets.symmetric(
              horizontal: 28,
              vertical: isShort ? 18 : 30,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: isShort ? 44 : 52,
                  height: isShort ? 44 : 52,
                  decoration: BoxDecoration(
                    color: palette.accentSurface,
                    shape: BoxShape.circle,
                  ),
                  child: Icon(
                    supportsComicChoice
                        ? Icons.auto_awesome_motion_outlined
                        : Icons.movie_outlined,
                    size: isShort ? 22 : 26,
                    color: palette.onAccentSurface,
                  ),
                ),
                SizedBox(height: isShort ? 12 : 18),
                Text(
                  headline,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.titleMedium,
                ),
                if (canControl) ...[
                  SizedBox(height: isShort ? 14 : 22),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton(
                      key: const ValueKey('watch_empty_open_episodes_btn'),
                      onPressed: onOpenEpisodes,
                      child: const Text('选择影片'),
                    ),
                  ),
                  if (supportsComicChoice) ...[
                    const SizedBox(height: 8),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton.tonalIcon(
                        key: const ValueKey('watch_empty_open_comic_btn'),
                        onPressed: onOpenComicPicker,
                        icon: const Icon(Icons.menu_book_outlined, size: 18),
                        label: const Text('选择漫画'),
                      ),
                    ),
                  ],
                  if (onOpenPluginSearch != null) ...[
                    const SizedBox(height: 6),
                    TextButton(
                      key: const ValueKey('watch_empty_open_plugin_search_btn'),
                      onPressed: onOpenPluginSearch,
                      child: const Text('搜索更多扩展'),
                    ),
                  ],
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
