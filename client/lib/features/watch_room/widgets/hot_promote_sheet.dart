import '../../../core/protocol/ws_models.dart';
import '../../../theme/cadence_theme.dart';
import '../../../theme/material_compat.dart';

/// Non-destructive Hot-Promote overlay panel for upgrading Solo playback
/// mid-episode into Private Duo or Party Room without restarting the stream.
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
    final tokens = context.cadence;
    final duo = CadenceModePalette.duoPrivate;
    final party = CadenceModePalette.partyRoom;
    final posStr = CadenceTypography.formatDuration(widget.currentPosition);

    return Container(
      key: const ValueKey('watch_hot_promote_panel'),
      decoration: BoxDecoration(
        color: tokens.overlayHudStrong,
        border: Border(left: BorderSide(color: tokens.borderDefault)),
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
                    Icons.group_add_rounded,
                    size: 20,
                    color: CadenceModePalette.solo.accentSoft,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '拉人同看 · 不断流热升级',
                      style: CadenceTypography.titleCard(tokens),
                    ),
                  ),
                  IconButton(
                    tooltip: '关闭',
                    onPressed: widget.onClose,
                    icon: Icon(
                      Icons.close_rounded,
                      size: 19,
                      color: tokens.textSecondary,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(11),
                decoration: BoxDecoration(
                  color: tokens.surfaceCard,
                  borderRadius: BorderRadius.circular(tokens.radiusControl),
                  border: Border.all(color: tokens.borderSubtle),
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.play_circle_outline_rounded,
                      size: 17,
                      color: tokens.semanticSuccess,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        '当前播放：${widget.mediaTitle}',
                        style: CadenceTypography.labelCaption(
                          tokens,
                          color: tokens.textPrimary,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      posStr,
                      style: CadenceTypography.tabular(
                        CadenceTypography.labelCaption(
                          tokens,
                          color: CadenceModePalette.solo.accent,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              Text(
                '底层视频流保持播放不断流，对方入房就绪后自动对齐至当前画面秒数。',
                style: CadenceTypography.labelMicro(tokens),
              ),
              const SizedBox(height: 16),

              // Option A: Private Duo
              _PromoteOptionCard(
                key: const ValueKey('hot_promote_duo_option'),
                icon: Icons.favorite_rounded,
                accent: duo.accent,
                accentSurface: duo.accentSurface,
                accentBorder: duo.accentBorder,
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

              // Option B: Party Room
              _PromoteOptionCard(
                key: const ValueKey('hot_promote_party_option'),
                icon: Icons.groups_rounded,
                accent: party.accent,
                accentSurface: party.accentSurface,
                accentBorder: party.accentBorder,
                title: '升级为「好友多人放映厅」',
                subtitle: '生成可复用 6 位房间码，支持多位好友空降追平、智能缓冲点名与房主控场。',
                actionLabel: '创建 $_partyMaxMembers 人放映厅',
                busy: widget.busy,
                extraContent: Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [4, 8, 12, 16].map((n) {
                    final selected = _partyMaxMembers == n;
                    return ChoiceChip(
                      selected: selected,
                      visualDensity: VisualDensity.compact,
                      label: Text(
                        '$n 人',
                        style: CadenceTypography.tabular(
                          CadenceTypography.labelMicro(
                            tokens,
                            color: selected
                                ? tokens.textOnAccent
                                : tokens.textPrimary,
                          ),
                        ),
                      ),
                      selectedColor: party.accent,
                      backgroundColor: tokens.surfaceInput,
                      side: BorderSide(
                        color: selected ? party.accent : tokens.borderSubtle,
                      ),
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
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: tokens.semanticDanger.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(tokens.radiusSm),
                    border: Border.all(
                      color: tokens.semanticDanger.withValues(alpha: 0.45),
                    ),
                  ),
                  child: Text(
                    widget.errorText!,
                    style: CadenceTypography.labelCaption(
                      tokens,
                      color: tokens.semanticDanger,
                    ),
                  ),
                ),
              ],

              const SizedBox(height: 14),
              InkWell(
                onTap: () =>
                    setState(() => _showServerFields = !_showServerFields),
                borderRadius: BorderRadius.circular(tokens.radiusSm),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Row(
                    children: [
                      Icon(
                        _showServerFields
                            ? Icons.expand_less_rounded
                            : Icons.tune_rounded,
                        size: 16,
                        color: tokens.textSecondary,
                      ),
                      const SizedBox(width: 6),
                      Text(
                        _showServerFields ? '收起同步中转服配置' : '修改同步中转服或昵称',
                        style: CadenceTypography.labelCaption(tokens),
                      ),
                    ],
                  ),
                ),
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
  final Color accent;
  final Color accentSurface;
  final Color accentBorder;
  final String title;
  final String subtitle;
  final String actionLabel;
  final bool busy;
  final Widget? extraContent;
  final VoidCallback onTap;

  const _PromoteOptionCard({
    super.key,
    required this.icon,
    required this.accent,
    required this.accentSurface,
    required this.accentBorder,
    required this.title,
    required this.subtitle,
    required this.actionLabel,
    required this.busy,
    required this.onTap,
    this.extraContent,
  });

  @override
  Widget build(BuildContext context) {
    final tokens = context.cadence;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: tokens.surfaceCard,
        borderRadius: BorderRadius.circular(tokens.radiusControl),
        border: Border.all(color: accentBorder.withValues(alpha: 0.7)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 30,
                height: 30,
                decoration: BoxDecoration(
                  color: accentSurface,
                  borderRadius: BorderRadius.circular(tokens.radiusSm),
                ),
                child: Icon(icon, size: 16, color: accent),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  title,
                  style: CadenceTypography.titleSection(tokens),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(subtitle, style: CadenceTypography.labelCaption(tokens)),
          if (extraContent != null) ...[
            const SizedBox(height: 10),
            extraContent!,
          ],
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: accent,
                foregroundColor: tokens.textOnAccent,
              ),
              onPressed: busy ? null : onTap,
              child: Text(actionLabel),
            ),
          ),
        ],
      ),
    );
  }
}
