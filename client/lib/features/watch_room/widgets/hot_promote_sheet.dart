import '../../../core/protocol/ws_models.dart';
import '../../../theme/apple_hig_widgets.dart';
import '../../../theme/cadence_theme.dart';
import '../../../theme/material_compat.dart';

/// Clean side/bottom drawer for inviting friends mid-episode without
/// interrupting local video playback.
class HotPromotePanel extends StatefulWidget {
  final String initialServerUrl;
  final String initialNickname;
  final Duration currentPosition;
  final String mediaTitle;
  final bool busy;
  final bool mediaLoading;
  final String? mediaErrorText;
  final VoidCallback? onRetryMedia;
  final String? errorText;
  final bool isSidePanel;
  final VoidCallback onClose;
  final Future<void> Function({
    required SessionMode targetMode,
    required String serverUrl,
    required String nickname,
    required int maxMembers,
    String spaceName,
    String description,
    String? controlMode,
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
    this.mediaLoading = false,
    this.mediaErrorText,
    this.onRetryMedia,
    this.errorText,
    this.isSidePanel = true,
  });

  @override
  State<HotPromotePanel> createState() => _HotPromotePanelState();
}

class _HotPromotePanelState extends State<HotPromotePanel> {
  late final TextEditingController _serverCtrl;
  late final TextEditingController _nicknameCtrl;
  final TextEditingController _roomNameCtrl = TextEditingController();
  final TextEditingController _roomDescCtrl = TextEditingController();
  int _partyMaxMembers = 8;
  String _partyControlMode = 'CO_CONTROL';
  bool _showServerFields = false;
  String? _validationError;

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
    _roomNameCtrl.dispose();
    _roomDescCtrl.dispose();
    super.dispose();
  }

  void _submit(SessionMode targetMode) {
    final name = roomText(_roomNameCtrl.text.trim(), 40);
    if (name == null) {
      setState(() => _validationError = '房间名需为 40 字以内纯文本，不含链接或换行');
      return;
    }
    final desc = targetMode == SessionMode.partyRoom
        ? roomText(_roomDescCtrl.text.trim(), 160)
        : '';
    if (desc == null) {
      setState(() => _validationError = '房间描述需为 160 字以内纯文本，不含链接或换行');
      return;
    }
    setState(() => _validationError = null);
    final nick = _nicknameCtrl.text.trim();
    widget.onPromote(
      targetMode: targetMode,
      serverUrl: _serverCtrl.text.trim(),
      nickname: nick.isEmpty
          ? (targetMode == SessionMode.duoPrivate ? '我' : '房主')
          : nick,
      maxMembers: targetMode == SessionMode.duoPrivate ? 2 : _partyMaxMembers,
      spaceName: name,
      description: desc,
      controlMode:
          targetMode == SessionMode.partyRoom ? _partyControlMode : null,
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final posStr = CadenceTypography.formatDuration(widget.currentPosition);

    final extraBottom = cadenceExtraBottomClearance(context);
    final submitDisabled =
        widget.busy || widget.mediaLoading || widget.mediaErrorText != null;

    final edge = BorderSide(
      color: colorScheme.outlineVariant,
      width: CadenceTokens.hairlineWidth,
    );
    return Container(
      key: const ValueKey('watch_hot_promote_panel'),
      decoration: BoxDecoration(
        color: colorScheme.surface,
        border: widget.isSidePanel ? Border(left: edge) : Border(top: edge),
      ),
      child: SafeArea(
        top: widget.isSidePanel,
        left: !widget.isSidePanel,
        child: Column(
          children: [
            AppleSheetHeader(
              title: '邀请一起看',
              subtitle: widget.mediaTitle,
              showGrabber: !widget.isSidePanel,
              onClose: widget.onClose,
              trailing: Text(
                posStr,
                style: CadenceTypography.tabular(
                  theme.textTheme.labelMedium ?? const TextStyle(),
                ).copyWith(color: colorScheme.primary),
              ),
            ),
            Expanded(
              child: SingleChildScrollView(
                padding: EdgeInsets.fromLTRB(16, 18, 16, 24 + extraBottom),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    TextField(
                      key: const ValueKey('hot_promote_name_input'),
                      controller: _roomNameCtrl,
                      maxLength: 40,
                      onChanged: (_) {
                        if (_validationError != null) {
                          setState(() => _validationError = null);
                        }
                      },
                      decoration: const InputDecoration(
                        labelText: '房间名（可选）',
                        hintText: '留空使用默认房间名',
                        isDense: true,
                        counterText: '',
                      ),
                    ),
                    const SizedBox(height: 14),
                    if (widget.mediaLoading) ...[
                      Container(
                        key: const ValueKey('hot_promote_media_loading'),
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 10),
                        decoration: BoxDecoration(
                          color: colorScheme.surfaceContainerHigh,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Row(
                          children: [
                            SizedBox(
                              width: 14,
                              height: 14,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: colorScheme.primary,
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                '正在解析所选剧集，就绪后可发起一起看…',
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: colorScheme.onSurfaceVariant,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 14),
                    ] else if (widget.mediaErrorText != null) ...[
                      Container(
                        key: const ValueKey('hot_promote_media_error'),
                        width: double.infinity,
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: colorScheme.errorContainer,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              widget.mediaErrorText!,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: colorScheme.onErrorContainer,
                              ),
                            ),
                            if (widget.onRetryMedia != null) ...[
                              const SizedBox(height: 8),
                              FilledButton.tonalIcon(
                                key: const ValueKey(
                                    'hot_promote_media_retry_btn'),
                                onPressed: widget.onRetryMedia,
                                icon:
                                    const Icon(Icons.refresh_rounded, size: 16),
                                label: const Text('重新解析'),
                              ),
                            ],
                          ],
                        ),
                      ),
                      const SizedBox(height: 14),
                    ],
                    _PromoteOptionCard(
                      key: const ValueKey('hot_promote_duo_option'),
                      icon: Icons.favorite_outline_rounded,
                      badgeBackground: colorScheme.tertiaryContainer,
                      badgeForeground: colorScheme.onTertiaryContainer,
                      title: '情侣房',
                      subtitle: '双人专属，成团即锁房，含专属亲密互动',
                      actionLabel:
                          widget.mediaLoading ? '正在加载所选剧集…' : '创建情侣房并邀请',
                      busy: submitDisabled,
                      onTap: () => _submit(SessionMode.duoPrivate),
                    ),
                    const SizedBox(height: 14),
                    _PromoteOptionCard(
                      key: const ValueKey('hot_promote_party_option'),
                      icon: Icons.groups_outlined,
                      badgeBackground: colorScheme.secondaryContainer,
                      badgeForeground: colorScheme.onSecondaryContainer,
                      title: '多人房',
                      subtitle: '邀请码可复用，支持房主设置与主持人移交',
                      actionLabel: widget.mediaLoading
                          ? '正在加载所选剧集…'
                          : '创建 $_partyMaxMembers 人多人房',
                      busy: submitDisabled,
                      extraContent: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          TextField(
                            key: const ValueKey('hot_promote_desc_input'),
                            controller: _roomDescCtrl,
                            maxLength: 160,
                            onChanged: (_) {
                              if (_validationError != null) {
                                setState(() => _validationError = null);
                              }
                            },
                            decoration: const InputDecoration(
                              labelText: '房间描述（可选）',
                              hintText: '一句话简介',
                              isDense: true,
                              counterText: '',
                            ),
                          ),
                          const SizedBox(height: 10),
                          AppleSlidingSegmentedControl<int>(
                            expand: true,
                            groupValue: _partyMaxMembers,
                            children: {
                              for (final count in const [4, 8, 12, 16])
                                count: Text('$count 人'),
                            },
                            onValueChanged: (count) =>
                                setState(() => _partyMaxMembers = count),
                          ),
                          const SizedBox(height: 10),
                          SizedBox(
                            width: double.infinity,
                            child: SegmentedButton<String>(
                              key: const ValueKey(
                                  'hot_promote_control_mode_segment'),
                              showSelectedIcon: false,
                              style: SegmentedButton.styleFrom(
                                visualDensity: VisualDensity.compact,
                                selectedBackgroundColor:
                                    colorScheme.primaryContainer,
                                selectedForegroundColor:
                                    colorScheme.onPrimaryContainer,
                                side: edge,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(
                                      context.cadence.radiusControl),
                                ),
                              ),
                              segments: const [
                                ButtonSegment<String>(
                                  value: 'CO_CONTROL',
                                  label: Text(
                                    '共同操作',
                                    key:
                                        ValueKey('hot_promote_mode_co_control'),
                                  ),
                                ),
                                ButtonSegment<String>(
                                  value: 'HOST_ONLY',
                                  label: Text(
                                    '主持人模式',
                                    key: ValueKey('hot_promote_mode_host_only'),
                                  ),
                                ),
                              ],
                              selected: {_partyControlMode},
                              onSelectionChanged: (sel) =>
                                  setState(() => _partyControlMode = sel.first),
                            ),
                          ),
                        ],
                      ),
                      onTap: () => _submit(SessionMode.partyRoom),
                    ),
                    if (_validationError != null ||
                        widget.errorText != null) ...[
                      const SizedBox(height: 14),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: colorScheme.errorContainer,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Text(
                          _validationError ?? widget.errorText!,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colorScheme.onErrorContainer,
                          ),
                        ),
                      ),
                    ],
                    const SizedBox(height: 14),
                    TextButton.icon(
                      onPressed: () => setState(
                          () => _showServerFields = !_showServerFields),
                      icon: Icon(
                        _showServerFields
                            ? Icons.expand_less_rounded
                            : Icons.tune_rounded,
                        size: 16,
                      ),
                      label: Text(_showServerFields ? '收起服务器配置' : '修改服务器或昵称'),
                    ),
                    if (_showServerFields) ...[
                      const SizedBox(height: 8),
                      TextField(
                        controller: _serverCtrl,
                        decoration: const InputDecoration(
                          labelText: '同步服务器地址',
                          isDense: true,
                        ),
                      ),
                      const SizedBox(height: 10),
                      TextField(
                        controller: _nicknameCtrl,
                        decoration: const InputDecoration(
                          labelText: '显示昵称',
                          isDense: true,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ],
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
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: badgeBackground,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(icon, size: 18, color: badgeForeground),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: theme.textTheme.titleSmall),
                    const SizedBox(height: 2),
                    Text(subtitle, style: theme.textTheme.bodySmall),
                  ],
                ),
              ),
            ],
          ),
          if (extraContent != null) ...[
            const SizedBox(height: 12),
            extraContent!,
          ],
          const SizedBox(height: 14),
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: busy ? null : onTap,
              child: Text(actionLabel),
            ),
          ),
        ],
      ),
    );
  }
}
