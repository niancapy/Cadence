import '../../../core/protocol/ws_models.dart';
import '../../../core/sync/sync_session_controller.dart';
import '../../../theme/cadence_theme.dart';
import '../../../theme/material_compat.dart';
import '../../plugins/plugin_hub_controller.dart';

/// Z3 + Z4 synchronization overlays for `WatchPage`.
/// Translucent video pills stay white-on-dark for legibility over video frames;
/// Cards & Dialogs (`WatchEmptyMediaGuide`, `PartyMembersDialog`,
/// `PluginAlignLoadingOverlay`, `MediaResolveErrorOverlay`) use native Material 3
/// surfaces that adapt seamlessly to Light and Dark themes.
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

  static const Color _hudPartyAccent = Color(0xFF90CAF9);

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
        border: Border.all(color: _hudPartyAccent.withValues(alpha: 0.45)),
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
                    '（${exempted.take(2).join('、')}切后台/暂离免等）',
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
                  '已暂离房间进度 · 落后 $lagStr · 点击一键追上大部队',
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
                ? const Color(0xFFF4B4C6)
                : CadenceTypography.memberColorFor(item.colorHex);
            return Container(
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
              decoration: BoxDecoration(
                color: tokens.overlayHud,
                borderRadius: BorderRadius.circular(tokens.radiusControl),
                border: Border.all(color: color.withValues(alpha: 0.45)),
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

/// Non-modal gentle concentric ripple & toast for Private Duo `POKE`.
class DuoPokeRippleOverlay extends StatelessWidget {
  final Animation<double> progress;
  final String? toastText;

  const DuoPokeRippleOverlay({
    super.key,
    required this.progress,
    required this.toastText,
  });

  static const Color _pokePrimary = Color(0xFFF4B4C6);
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
                        color: _pokePrimary.withValues(alpha: 0.55),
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

/// Native Material 3 Party Room member roster dialog adapting to Light & Dark.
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
      icon: const Icon(Icons.groups_outlined),
      title: Text(
        '房间成员 (${members.where((m) => m.isOnline).length}/${members.length})',
        style: CadenceTypography.tabular(
          theme.textTheme.titleLarge ?? const TextStyle(),
        ),
      ),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 360, maxHeight: 340),
        child: members.isEmpty
            ? Text(
                '暂无在线成员列表，等待同步快照...',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              )
            : ListView.separated(
                shrinkWrap: true,
                itemCount: members.length,
                separatorBuilder: (_, __) => const Divider(height: 1),
                itemBuilder: (context, index) {
                  final m = members[index];
                  final color = CadenceTypography.memberColorFor(m.colorHex);
                  final fg = color.computeLuminance() > 0.45
                      ? Colors.black87
                      : Colors.white;
                  final isHost =
                      m.deviceId == session.hostDeviceId || m.role == 'HOST';
                  final isTimekeeper = m.deviceId == session.timekeeperId;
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
                            foreground: colorScheme.onPrimaryContainer,
                          ),
                        if (isTimekeeper)
                          _RoleTag(
                            label: 'Timekeeper',
                            background: colorScheme.secondaryContainer,
                            foreground: colorScheme.onSecondaryContainer,
                          ),
                      ],
                    ),
                    subtitle: Text(_memberStateText(m)),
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

/// Restrained video overlay indicator for double-tap seek, volume, and speed.
class CinemaGestureIndicator extends StatelessWidget {
  final IconData icon;
  final String label;

  const CinemaGestureIndicator({
    super.key,
    required this.icon,
    required this.label,
  });

  @override
  Widget build(BuildContext context) {
    final tokens = context.cadence;
    return IgnorePointer(
      child: Container(
        key: const ValueKey('watch_gesture_indicator'),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        decoration: BoxDecoration(
          color: tokens.overlayHudStrong,
          borderRadius: BorderRadius.circular(tokens.radiusPill),
          border: Border.all(color: tokens.videoHudBorder),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 20, color: tokens.videoHudForeground),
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
        width: 240,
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
          border: Border.all(color: _hudWarning.withValues(alpha: 0.6)),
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

/// Z6 3-step loading card for missing plugin auto-alignment & stream resolve.
/// Uses native Material 3 Card adapting automatically to Light & Dark themes.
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
    '1. 校验插件源',
    '2. 自动拉取安装',
    '3. 解析片源缓冲',
  ];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final tokens = context.cadence;
    final activeStep = state.stepIndex;
    final pluginId = state.descriptor?.pluginId ?? '';

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: Card(
            key: const ValueKey('watch_plugin_align_overlay'),
            elevation: 6,
            color: colorScheme.surfaceContainerHigh,
            child: Padding(
              padding: const EdgeInsets.all(20),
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
                              ? '缺失插件自动对齐中'
                              : '正在本地解析片源',
                          style: theme.textTheme.titleMedium,
                        ),
                      ),
                    ],
                  ),
                  if (pluginId.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Text(
                      '插件：$pluginId',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                  const SizedBox(height: 10),
                  Text(
                    state.message ?? '正在准备播放流…',
                    style: theme.textTheme.bodyMedium,
                  ),
                  const SizedBox(height: 14),
                  for (int i = 0; i < _steps.length; i++)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 7),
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
                      child: Text(isSolo ? '取消返回' : '退回独看'),
                    ),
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

/// Z6 parse/install failure card with native Material 3 styling for Light & Dark.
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
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: Card(
            key: const ValueKey('watch_media_error_overlay'),
            elevation: 6,
            color: colorScheme.surfaceContainerHigh,
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(
                        Icons.error_outline_rounded,
                        size: 22,
                        color: colorScheme.error,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          '片源解析失败',
                          style: theme.textTheme.titleMedium,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Text(message, style: theme.textTheme.bodyMedium),
                  const SizedBox(height: 16),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      OutlinedButton(
                        onPressed: onFallback,
                        child: Text(isSolo ? '返回片库' : '退回独看'),
                      ),
                      const SizedBox(width: 10),
                      FilledButton.icon(
                        key: const ValueKey('watch_media_retry_btn'),
                        onPressed: onRetry,
                        icon: const Icon(Icons.refresh_rounded, size: 17),
                        label: const Text('重试解析'),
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

/// Non-destructive center guidance card shown when entering an empty WatchPage.
/// Uses native Material 3 Card that adapts cleanly to Light and Dark themes.
class WatchEmptyMediaGuide extends StatelessWidget {
  final SessionMode mode;
  final bool canControl;
  final VoidCallback onOpenEpisodes;
  final VoidCallback? onOpenPluginSearch;

  const WatchEmptyMediaGuide({
    super.key,
    required this.mode,
    required this.canControl,
    required this.onOpenEpisodes,
    this.onOpenPluginSearch,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final palette = context.cadence.modePalette;
    final isSolo = mode == SessionMode.solo;
    final headline = canControl
        ? (isSolo ? '尚未选片 · 点击选择剧集/搜索片源开始播放' : '尚未选片 · 点击选择剧集/搜索片源开始同看')
        : '尚未选片 · 等待房主选择剧集开始同看';
    final subtitle = canControl
        ? (isSolo
            ? '可从内置公开测试片库直接挑选，或通过插件中心检索剧目。'
            : '选定剧集后将仅向房间同步逻辑片源坐标，各端本地独立解析播放。')
        : '当前为房主控场模式，房主选片后将自动同步准备并开播。';

    return ConstrainedBox(
      key: const ValueKey('watch_empty_media_guide'),
      constraints: const BoxConstraints(maxWidth: 440),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20),
        child: Card(
          elevation: 6,
          color: colorScheme.surfaceContainerHigh,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 22),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                CircleAvatar(
                  radius: 24,
                  backgroundColor: palette.accentSurface,
                  foregroundColor: palette.onAccentSurface,
                  child: const Icon(Icons.movie_filter_outlined, size: 24),
                ),
                const SizedBox(height: 14),
                Text(
                  headline,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.titleMedium,
                ),
                const SizedBox(height: 6),
                Text(
                  subtitle,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
                if (canControl) ...[
                  const SizedBox(height: 18),
                  Wrap(
                    spacing: 10,
                    runSpacing: 8,
                    alignment: WrapAlignment.center,
                    children: [
                      FilledButton.icon(
                        key: const ValueKey('watch_empty_open_episodes_btn'),
                        onPressed: onOpenEpisodes,
                        icon: const Icon(Icons.playlist_play_rounded, size: 18),
                        label: const Text('选择剧集 / 演示片库'),
                      ),
                      if (onOpenPluginSearch != null)
                        OutlinedButton.icon(
                          key: const ValueKey(
                              'watch_empty_open_plugin_search_btn'),
                          onPressed: onOpenPluginSearch,
                          icon: const Icon(Icons.search_rounded, size: 17),
                          label: const Text('搜索插件片源'),
                        ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
