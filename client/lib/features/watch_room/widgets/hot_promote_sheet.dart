import '../../../core/protocol/ws_models.dart';
import '../../../theme/cadence_theme.dart';
import '../../../theme/material_compat.dart';

/// Non-destructive Hot-Promote panel for upgrading Solo playback mid-episode
/// into Private Duo or Party Room without restarting the stream.
/// Styled with native Material 3 cards adapting to Light & Dark themes.
class HotPromotePanel extends StatefulWidget {
  final String initialServerUrl;
  final String initialNickname;
  final Duration currentPosition;
  final String mediaTitle;
  final bool busy;
  final String? errorText;
  final VoidCallback onClose;
  final Future<void> Function({
    required SessionMode targetMode,
    required String serverUrl,
    required String nickname,
    required int maxMembers,
  }) onPromote;

  const HotPromotePanel({
    super.key,
    required this.initialServerUrl,
    required this.initialNickname,
    required this.currentPosition,
    required this.mediaTitle,
    required this.busy,
    required this.onClose,
    required this.onPromote,
    this.errorText,
  });

  @override
  State<HotPromotePanel> createState() => _HotPromotePanelState();
}

class _HotPromotePanelState extends State<HotPromotePanel> {
  late final TextEditingController _serverCtrl;
  late final TextEditingController _nicknameCtrl;
  int _partyMaxMembers = 8;
  bool _showServerFields = false;

  @override
  void initState() {
    super.initState();
    _serverCtrl = TextEditingController(text: widget.initialServerUrl);
    _nicknameCtrl = TextEditingController(text: widget.initialNickname);
    _showServerFields = widget.initialServerUrl.trim().isEmpty;
  }

  @override
  void dispose() {
    _serverCtrl.dispose();
    _nicknameCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final tokens = context.cadence;
    final posStr = CadenceTypography.formatDuration(widget.currentPosition);

    return Container(
      key: const ValueKey('watch_hot_promote_panel'),
      decoration: BoxDecoration(
        color: colorScheme.surface,
        border: Border(left: BorderSide(color: colorScheme.outlineVariant)),
      ),
      child: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(18, 14, 18, 22),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(
                    Icons.group_add_outlined,
                    size: 21,
                    color: colorScheme.primary,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '拉人同看 · 不断流热升级',
                      style: theme.textTheme.titleMedium,
                    ),
                  ),
                  IconButton(
                    tooltip: '关闭',
                    onPressed: widget.onClose,
                    icon: const Icon(Icons.close_rounded, size: 20),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Card.filled(
                color: colorScheme.surfaceContainerLow,
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Row(
                    children: [
                      Icon(
                        Icons.play_circle_outline_rounded,
                        size: 18,
                        color: tokens.semanticSuccess,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          '当前播放：${widget.mediaTitle}',
                          style: theme.textTheme.bodySmall,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        posStr,
                        style: CadenceTypography.tabular(
                          (theme.textTheme.labelMedium ?? const TextStyle())
                              .copyWith(color: colorScheme.primary),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Text(
                '底层视频流保持播放不断流，对方入房就绪后自动对齐至当前画面秒数。',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 16),
              _PromoteOptionCard(
                key: const ValueKey('hot_promote_duo_option'),
                icon: Icons.favorite_outline_rounded,
                badgeBackground: colorScheme.tertiaryContainer,
                badgeForeground: colorScheme.onTertiaryContainer,
                title: '升级为「私密双人空间」',
                subtitle: '生成一次性 6 位配对码，伴侣绑定后立即永久锁房（2/2）并共享续播进度。',
                actionLabel: '创建私密双人并同步',
                busy: widget.busy,
                onTap: () => widget.onPromote(
                  targetMode: SessionMode.duoPrivate,
                  serverUrl: _serverCtrl.text.trim(),
                  nickname: _nicknameCtrl.text.trim().isEmpty
                      ? '我'
                      : _nicknameCtrl.text.trim(),
                  maxMembers: 2,
                ),
              ),
              const SizedBox(height: 12),
              _PromoteOptionCard(
                key: const ValueKey('hot_promote_party_option'),
                icon: Icons.groups_outlined,
                badgeBackground: colorScheme.secondaryContainer,
                badgeForeground: colorScheme.onSecondaryContainer,
                title: '升级为「好友多人放映厅」',
                subtitle: '生成可复用 6 位房间码，支持多位好友空降追平、智能缓冲点名与房主控场。',
                actionLabel: '创建 $_partyMaxMembers 人放映厅',
                busy: widget.busy,
                extraContent: Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [4, 8, 12, 16].map((n) {
                    return ChoiceChip(
                      selected: _partyMaxMembers == n,
                      visualDensity: VisualDensity.compact,
                      label: Text('$n 人'),
                      onSelected: (_) => setState(() => _partyMaxMembers = n),
                    );
                  }).toList(),
                ),
                onTap: () => widget.onPromote(
                  targetMode: SessionMode.partyRoom,
                  serverUrl: _serverCtrl.text.trim(),
                  nickname: _nicknameCtrl.text.trim().isEmpty
                      ? '房主'
                      : _nicknameCtrl.text.trim(),
                  maxMembers: _partyMaxMembers,
                ),
              ),
              if (widget.errorText != null) ...[
                const SizedBox(height: 12),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: colorScheme.errorContainer,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    widget.errorText!,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colorScheme.onErrorContainer,
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 12),
              TextButton.icon(
                onPressed: () =>
                    setState(() => _showServerFields = !_showServerFields),
                icon: Icon(
                  _showServerFields
                      ? Icons.expand_less_rounded
                      : Icons.tune_rounded,
                  size: 17,
                ),
                label: Text(_showServerFields ? '收起同步中转服配置' : '修改同步中转服或昵称'),
              ),
              if (_showServerFields) ...[
                const SizedBox(height: 8),
                TextField(
                  controller: _serverCtrl,
                  decoration: const InputDecoration(
                    labelText: '同步中转服地址',
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _nicknameCtrl,
                  decoration: const InputDecoration(
                    labelText: '房间昵称',
                    isDense: true,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _PromoteOptionCard extends StatelessWidget {
  final IconData icon;
  final Color badgeBackground;
  final Color badgeForeground;
  final String title;
  final String subtitle;
  final String actionLabel;
  final bool busy;
  final Widget? extraContent;
  final VoidCallback onTap;

  const _PromoteOptionCard({
    super.key,
    required this.icon,
    required this.badgeBackground,
    required this.badgeForeground,
    required this.title,
    required this.subtitle,
    required this.actionLabel,
    required this.busy,
    required this.onTap,
    this.extraContent,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    return Card.outlined(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                CircleAvatar(
                  radius: 16,
                  backgroundColor: badgeBackground,
                  foregroundColor: badgeForeground,
                  child: Icon(icon, size: 17),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(title, style: theme.textTheme.titleSmall),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              subtitle,
              style: theme.textTheme.bodySmall?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
            ),
            if (extraContent != null) ...[
              const SizedBox(height: 10),
              extraContent!,
            ],
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: busy ? null : onTap,
                child: Text(actionLabel),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
