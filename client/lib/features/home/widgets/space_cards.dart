import 'package:flutter/services.dart';

import '../../../theme/cadence_theme.dart';
import '../../../theme/material_compat.dart';

/// Persisted/session preview for a bound Private Duo space on HomeHub.
@immutable
class DuoSpaceSummary {
  final String spaceId;
  final String spaceName;
  final String partnerNickname;
  final bool partnerOnline;
  final bool partnerWaiting;
  final bool isLocked;
  final String lastMediaTitle;
  final String lastEpisodeTitle;
  final int lastPosMs;
  final int totalDurationMs;
  final String? inviteCode;

  const DuoSpaceSummary({
    required this.spaceId,
    required this.spaceName,
    this.partnerNickname = '伴侣',
    this.partnerOnline = false,
    this.partnerWaiting = false,
    this.isLocked = true,
    this.lastMediaTitle = '',
    this.lastEpisodeTitle = '',
    this.lastPosMs = 0,
    this.totalDurationMs = 0,
    this.inviteCode,
  });

  bool get hasResumeMedia => lastMediaTitle.isNotEmpty;
}

/// Configuration result returned by the lightweight Party Room creation dialog.
@immutable
class PartyCreateConfig {
  final String spaceName;
  final int maxMembers;
  final String initialControlMode; // HOST_ONLY | CO_CONTROL

  const PartyCreateConfig({
    required this.spaceName,
    required this.maxMembers,
    required this.initialControlMode,
  });
}

/// Private Duo card (`DUO_PRIVATE`) styled with native Material 3 `Card.outlined`
/// and restrained `tertiary` tonal badge.
class PrivateDuoCard extends StatefulWidget {
  final DuoSpaceSummary? boundSpace;
  final bool busy;
  final bool hasServerUrl;
  final String? errorText;
  final VoidCallback onCreateDuo;
  final ValueChanged<String> onJoinDuoByCode;
  final VoidCallback? onResumeBoundDuo;
  final VoidCallback? onResetBoundDuo;
  final VoidCallback? onCopyInviteCode;
  final VoidCallback? onOpenSyncSettings;

  const PrivateDuoCard({
    super.key,
    required this.boundSpace,
    required this.busy,
    this.hasServerUrl = true,
    required this.onCreateDuo,
    required this.onJoinDuoByCode,
    this.errorText,
    this.onResumeBoundDuo,
    this.onResetBoundDuo,
    this.onCopyInviteCode,
    this.onOpenSyncSettings,
  });

  @override
  State<PrivateDuoCard> createState() => _PrivateDuoCardState();
}

class _PrivateDuoCardState extends State<PrivateDuoCard> {
  final _codeCtrl = TextEditingController();
  bool _showPairInput = false;

  String get _cleanCode =>
      _codeCtrl.text.replaceAll(RegExp(r'\s+'), '').toUpperCase();

  @override
  void dispose() {
    _codeCtrl.dispose();
    super.dispose();
  }

  void _submitCode() {
    final code = _cleanCode;
    if (code.isEmpty || widget.busy) return;
    widget.onJoinDuoByCode(code);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final bound = widget.boundSpace;

    return Card.outlined(
      key: const ValueKey('home_private_duo_card'),
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                CircleAvatar(
                  radius: 18,
                  backgroundColor: colorScheme.tertiaryContainer,
                  foregroundColor: colorScheme.onTertiaryContainer,
                  child: const Icon(Icons.favorite_outline_rounded, size: 18),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        bound?.spaceName.isNotEmpty == true
                            ? bound!.spaceName
                            : '私密双人空间',
                        style: theme.textTheme.titleMedium,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      Text(
                        bound != null ? '上次看到这里 · 一键续播' : '2 人专属 · 持久记忆续播',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Tooltip(
                  message: '第 2 人绑定后配对码立即销毁并永久锁房，仅绑定当前两台设备',
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 9,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: colorScheme.tertiaryContainer,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.lock_outline_rounded,
                          size: 13,
                          color: colorScheme.onTertiaryContainer,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          '2/2 永久锁房',
                          style: CadenceTypography.tabular(
                            (theme.textTheme.labelSmall ?? const TextStyle())
                                .copyWith(
                              color: colorScheme.onTertiaryContainer,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            if (bound != null)
              _buildBoundContent(context, bound)
            else
              _buildUnboundContent(context),
          ],
        ),
      ),
    );
  }

  Widget _buildBoundContent(BuildContext context, DuoSpaceSummary bound) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final tokens = context.cadence;

    final statusColor = bound.partnerWaiting
        ? colorScheme.tertiary
        : bound.partnerOnline
            ? tokens.semanticSuccess
            : colorScheme.outline;
    final statusLabel = bound.partnerWaiting
        ? '${bound.partnerNickname} 正在房间等你'
        : bound.partnerOnline
            ? '${bound.partnerNickname} · 在线空闲'
            : '${bound.partnerNickname} · 离线（进度已同步）';

    final progress = bound.totalDurationMs > 0
        ? (bound.lastPosMs / bound.totalDurationMs).clamp(0.03, 0.99)
        : 0.35;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(Icons.circle, size: 9, color: statusColor),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                statusLabel,
                style: theme.textTheme.bodySmall,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Card.filled(
          color: colorScheme.surfaceContainerHighest,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        bound.hasResumeMedia
                            ? bound.lastMediaTitle
                            : '尚未选择共看片源',
                        style: theme.textTheme.titleSmall,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (bound.hasResumeMedia) ...[
                      const SizedBox(width: 8),
                      Text(
                        CadenceTypography.formatDuration(
                          Duration(milliseconds: bound.lastPosMs),
                        ),
                        style: CadenceTypography.tabular(
                          (theme.textTheme.labelMedium ?? const TextStyle())
                              .copyWith(color: colorScheme.tertiary),
                        ),
                      ),
                    ],
                  ],
                ),
                if (bound.lastEpisodeTitle.isNotEmpty) ...[
                  const SizedBox(height: 3),
                  Text(
                    '上次看到：${bound.lastEpisodeTitle}',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
                if (bound.hasResumeMedia) ...[
                  const SizedBox(height: 8),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(999),
                    child: LinearProgressIndicator(
                      value: progress,
                      minHeight: 4,
                      color: colorScheme.tertiary,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
        if (!bound.isLocked &&
            bound.inviteCode != null &&
            bound.inviteCode!.isNotEmpty) ...[
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            decoration: BoxDecoration(
              color: colorScheme.tertiaryContainer,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Row(
              children: [
                Icon(
                  Icons.vpn_key_outlined,
                  size: 16,
                  color: colorScheme.onTertiaryContainer,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '一次性配对码 ${CadenceTypography.formatRoomCode(bound.inviteCode!)}',
                    style: CadenceTypography.tabular(
                      (theme.textTheme.bodySmall ?? const TextStyle()).copyWith(
                        color: colorScheme.onTertiaryContainer,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
                if (widget.onCopyInviteCode != null)
                  TextButton.icon(
                    key: const ValueKey('home_duo_copy_code_btn'),
                    onPressed: widget.onCopyInviteCode,
                    icon: const Icon(Icons.copy_rounded, size: 15),
                    label: const Text('复制'),
                  ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 14),
        Row(
          children: [
            Expanded(
              child: FilledButton.icon(
                key: const ValueKey('home_duo_resume_cta'),
                onPressed: widget.busy ? null : widget.onResumeBoundDuo,
                icon: const Icon(Icons.play_arrow_rounded, size: 18),
                label: const Text('上次看到这里 · 一键续播'),
              ),
            ),
            if (widget.onResetBoundDuo != null) ...[
              const SizedBox(width: 8),
              IconButton.outlined(
                tooltip: '新建或更换配对空间',
                onPressed: widget.busy ? null : widget.onResetBoundDuo,
                icon: const Icon(Icons.swap_horiz_rounded, size: 18),
              ),
            ],
          ],
        ),
      ],
    );
  }

  Widget _buildUnboundContent(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '第 2 人输入 6 位配对码绑定后，配对码立即销毁并永久锁房，杜绝第 3 人误入；自动记住「上次看到这里」进度。',
          style: theme.textTheme.bodySmall?.copyWith(
            color: colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 14),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            FilledButton.icon(
              key: const ValueKey('home_duo_create_cta'),
              onPressed: widget.busy ? null : widget.onCreateDuo,
              icon: const Icon(Icons.add_rounded, size: 18),
              label: const Text('创建 2 人私密空间'),
            ),
            FilledButton.tonalIcon(
              key: const ValueKey('home_duo_toggle_pair_btn'),
              onPressed: widget.busy
                  ? null
                  : () => setState(() => _showPairInput = !_showPairInput),
              icon: const Icon(Icons.vpn_key_outlined, size: 16),
              label: Text(_showPairInput ? '收起配对码' : '输入伴侣配对码'),
            ),
          ],
        ),
        if (_showPairInput) ...[
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: TextField(
                  key: const ValueKey('home_duo_pair_input'),
                  controller: _codeCtrl,
                  onChanged: (_) => setState(() {}),
                  onSubmitted: (_) => _submitCode(),
                  textCapitalization: TextCapitalization.characters,
                  inputFormatters: [
                    FilteringTextInputFormatter.allow(RegExp(r'[A-Za-z0-9 ]')),
                    LengthLimitingTextInputFormatter(7),
                  ],
                  style: CadenceTypography.tabular(
                    (theme.textTheme.bodyMedium ?? const TextStyle()).copyWith(
                      letterSpacing: 1.6,
                    ),
                  ),
                  decoration: const InputDecoration(
                    hintText: '6 位配对码，如 482 910',
                    isDense: true,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              FilledButton(
                onPressed:
                    widget.busy || _cleanCode.isEmpty ? null : _submitCode,
                child: const Text('配对'),
              ),
            ],
          ),
        ],
        if (widget.errorText != null) ...[
          const SizedBox(height: 10),
          _InlineErrorMessage(message: widget.errorText!),
        ],
        if (!widget.hasServerUrl && widget.onOpenSyncSettings != null) ...[
          const SizedBox(height: 10),
          _UnconfiguredServerBanner(onConfigure: widget.onOpenSyncSettings!),
        ],
      ],
    );
  }
}

/// Party Room (`PARTY_ROOM`) card styled with native Material 3 `Card.outlined`.
class PartyRoomCard extends StatefulWidget {
  final bool busy;
  final bool hasServerUrl;
  final String? errorText;
  final String? activePartyCode;
  final String? activePartyName;
  final ValueChanged<String> onJoinByCode;
  final ValueChanged<PartyCreateConfig> onCreateParty;
  final VoidCallback? onCopyActivePartyCode;
  final VoidCallback? onReenterParty;
  final VoidCallback? onOpenSyncSettings;

  const PartyRoomCard({
    super.key,
    required this.busy,
    this.hasServerUrl = true,
    required this.onJoinByCode,
    required this.onCreateParty,
    this.errorText,
    this.activePartyCode,
    this.activePartyName,
    this.onCopyActivePartyCode,
    this.onReenterParty,
    this.onOpenSyncSettings,
  });

  @override
  State<PartyRoomCard> createState() => _PartyRoomCardState();
}

class _PartyRoomCardState extends State<PartyRoomCard> {
  final _joinCodeCtrl = TextEditingController();

  String get _cleanCode =>
      _joinCodeCtrl.text.replaceAll(RegExp(r'\s+'), '').toUpperCase();

  @override
  void dispose() {
    _joinCodeCtrl.dispose();
    super.dispose();
  }

  void _submitJoin() {
    final code = _cleanCode;
    if (code.isEmpty || widget.busy) return;
    widget.onJoinByCode(code);
  }

  Future<void> _openCreateDialog() async {
    final config = await showDialog<PartyCreateConfig>(
      context: context,
      builder: (_) => const PartyCreateDialog(),
    );
    if (config != null) {
      widget.onCreateParty(config);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Card.outlined(
      key: const ValueKey('home_party_room_card'),
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                CircleAvatar(
                  radius: 18,
                  backgroundColor: colorScheme.secondaryContainer,
                  foregroundColor: colorScheme.onSecondaryContainer,
                  child: const Icon(Icons.groups_outlined, size: 19),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '好友多人放映厅',
                        style: theme.textTheme.titleMedium,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      Text(
                        '支持 2–16 人 · 房主控场 / 自由协同',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Text(
              '可复用 6 位邀请码随时入场，支持智能缓冲点名屏障、房主锁房与成员本地暂离一键追平。',
              style: theme.textTheme.bodySmall?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    key: const ValueKey('home_party_code_input'),
                    controller: _joinCodeCtrl,
                    onChanged: (_) => setState(() {}),
                    onSubmitted: (_) => _submitJoin(),
                    textCapitalization: TextCapitalization.characters,
                    inputFormatters: [
                      FilteringTextInputFormatter.allow(RegExp(r'[A-Za-z0-9 ]')),
                      LengthLimitingTextInputFormatter(7),
                    ],
                    style: CadenceTypography.tabular(
                      (theme.textTheme.bodyMedium ?? const TextStyle())
                          .copyWith(letterSpacing: 1.6),
                    ),
                    decoration: InputDecoration(
                      hintText: '输入 6 位房间码（如 482 910）',
                      isDense: true,
                      enabledBorder: widget.errorText != null
                          ? OutlineInputBorder(
                              borderRadius: BorderRadius.circular(12),
                              borderSide: BorderSide(color: colorScheme.error),
                            )
                          : null,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton.tonal(
                  key: const ValueKey('home_party_join_btn'),
                  onPressed:
                      widget.busy || _cleanCode.isEmpty ? null : _submitJoin,
                  child: const Text('加入'),
                ),
              ],
            ),
            if (widget.errorText != null) ...[
              const SizedBox(height: 8),
              _InlineErrorMessage(message: widget.errorText!),
            ],
            if (widget.activePartyCode != null &&
                widget.activePartyCode!.isNotEmpty) ...[
              const SizedBox(height: 10),
              Container(
                key: const ValueKey('home_party_created_banner'),
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(
                  color: colorScheme.secondaryContainer,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            widget.activePartyName?.isNotEmpty == true
                                ? widget.activePartyName!
                                : '已创建的放映厅',
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: colorScheme.onSecondaryContainer,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          Text(
                            '房间码 ${CadenceTypography.formatRoomCode(widget.activePartyCode!)}',
                            style: CadenceTypography.tabular(
                              (theme.textTheme.bodyMedium ?? const TextStyle())
                                  .copyWith(
                                color: colorScheme.onSecondaryContainer,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (widget.onCopyActivePartyCode != null)
                      IconButton(
                        key: const ValueKey('home_party_copy_code_btn'),
                        tooltip: '复制房间码',
                        visualDensity: VisualDensity.compact,
                        onPressed: widget.onCopyActivePartyCode,
                        icon: Icon(
                          Icons.copy_rounded,
                          size: 17,
                          color: colorScheme.onSecondaryContainer,
                        ),
                      ),
                    if (widget.onReenterParty != null)
                      TextButton(
                        onPressed: widget.busy ? null : widget.onReenterParty,
                        child: const Text('回房'),
                      ),
                  ],
                ),
              ),
            ],
            if (!widget.hasServerUrl && widget.onOpenSyncSettings != null) ...[
              const SizedBox(height: 10),
              _UnconfiguredServerBanner(
                onConfigure: widget.onOpenSyncSettings!,
              ),
            ],
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                key: const ValueKey('home_party_create_btn'),
                onPressed: widget.busy ? null : _openCreateDialog,
                icon: const Icon(Icons.add_circle_outline_rounded, size: 18),
                label: const Text('创建新放映厅'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Lightweight 3-field Party Room creation dialog using native Material 3
/// `ChoiceChip` and `SegmentedButton<String>` for `HOST_ONLY` / `CO_CONTROL`.
class PartyCreateDialog extends StatefulWidget {
  const PartyCreateDialog({super.key});

  @override
  State<PartyCreateDialog> createState() => _PartyCreateDialogState();
}

class _PartyCreateDialogState extends State<PartyCreateDialog> {
  final _nameCtrl = TextEditingController(text: '周末开黑放映厅');
  int _maxMembers = 8;
  String _controlMode = 'HOST_ONLY';

  @override
  void dispose() {
    _nameCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return AlertDialog(
      icon: const Icon(Icons.groups_outlined),
      title: const Text('创建好友多人放映厅'),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 400),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: _nameCtrl,
              decoration: const InputDecoration(
                labelText: '房间名称',
                hintText: '输入放映厅名称',
                isDense: true,
              ),
            ),
            const SizedBox(height: 16),
            Text('人数上限', style: theme.textTheme.labelLarge),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [4, 8, 12, 16].map((count) {
                return ChoiceChip(
                  selected: _maxMembers == count,
                  label: Text('$count 人'),
                  onSelected: (_) => setState(() => _maxMembers = count),
                );
              }).toList(),
            ),
            const SizedBox(height: 16),
            Text('初始控场模式', style: theme.textTheme.labelLarge),
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: SegmentedButton<String>(
                segments: const [
                  ButtonSegment<String>(
                    value: 'HOST_ONLY',
                    icon: Icon(Icons.shield_outlined, size: 16),
                    label: Text(
                      '房主控场',
                      key: ValueKey('party_create_mode_host_only'),
                    ),
                  ),
                  ButtonSegment<String>(
                    value: 'CO_CONTROL',
                    icon: Icon(Icons.sync_alt_rounded, size: 16),
                    label: Text(
                      '自由协同',
                      key: ValueKey('party_create_mode_co_control'),
                    ),
                  ),
                ],
                selected: {_controlMode},
                onSelectionChanged: (selection) =>
                    setState(() => _controlMode = selection.first),
              ),
            ),
            const SizedBox(height: 6),
            Text(
              _controlMode == 'HOST_ONLY'
                  ? '成员暂停或拖动进度会自动进入本地暂离，随时一键追平。'
                  : '房间内所有成员均可同步暂停、快进或切换进度。',
              style: theme.textTheme.bodySmall?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          key: const ValueKey('party_create_submit_btn'),
          onPressed: () {
            final trimmed = _nameCtrl.text.trim();
            Navigator.of(context).pop(
              PartyCreateConfig(
                spaceName: trimmed.isEmpty ? '我的放映厅' : trimmed,
                maxMembers: _maxMembers,
                initialControlMode: _controlMode,
              ),
            );
          },
          child: const Text('立即创建并进房'),
        ),
      ],
    );
  }
}

/// Optional relay server & nickname dialog tucked behind the top status chip.
class SyncConnectionDialog extends StatefulWidget {
  final String initialServerUrl;
  final String initialNickname;

  const SyncConnectionDialog({
    super.key,
    required this.initialServerUrl,
    required this.initialNickname,
  });

  @override
  State<SyncConnectionDialog> createState() => _SyncConnectionDialogState();
}

class _SyncConnectionDialogState extends State<SyncConnectionDialog> {
  late final TextEditingController _serverCtrl;
  late final TextEditingController _nicknameCtrl;

  @override
  void initState() {
    super.initState();
    _serverCtrl = TextEditingController(text: widget.initialServerUrl);
    _nicknameCtrl = TextEditingController(text: widget.initialNickname);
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
    return AlertDialog(
      title: const Text('同步中转服与昵称设置'),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 400),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '仅私密双人与好友多人放映厅需要此地址；单人本地独看完全独立离线运行。',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _serverCtrl,
              decoration: const InputDecoration(
                labelText: '自建 Go 中转服地址',
                hintText: 'http://127.0.0.1:8080',
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _nicknameCtrl,
              decoration: const InputDecoration(
                labelText: '我的同看昵称',
                hintText: '例如：念念',
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () {
            Navigator.of(context).pop((
              serverUrl: _serverCtrl.text.trim(),
              nickname: _nicknameCtrl.text.trim(),
            ));
          },
          child: const Text('保存设置'),
        ),
      ],
    );
  }
}

class _InlineErrorMessage extends StatelessWidget {
  final String message;

  const _InlineErrorMessage({required this.message});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(Icons.error_outline_rounded, size: 16, color: colorScheme.error),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            message,
            style: theme.textTheme.bodySmall?.copyWith(
              color: colorScheme.error,
            ),
          ),
        ),
      ],
    );
  }
}

class _UnconfiguredServerBanner extends StatelessWidget {
  final VoidCallback onConfigure;

  const _UnconfiguredServerBanner({required this.onConfigure});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        children: [
          Icon(
            Icons.cloud_off_rounded,
            size: 16,
            color: colorScheme.onSurfaceVariant,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              '未配置同步中转服（单人本地播放不受影响）',
              style: theme.textTheme.bodySmall?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          TextButton(
            onPressed: onConfigure,
            style: TextButton.styleFrom(
              visualDensity: VisualDensity.compact,
              padding: const EdgeInsets.symmetric(horizontal: 8),
            ),
            child: const Text('去配置'),
          ),
        ],
      ),
    );
  }
}
