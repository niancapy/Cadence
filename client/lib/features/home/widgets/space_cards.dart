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

/// Private Duo card (`DUO_PRIVATE`) featuring Warm Ember palette,
/// `2/2 永久锁房` security anchor, shared resume snapshot, and create/pair code entry.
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
    final tokens = context.cadence;
    final duo = CadenceModePalette.duoPrivate;
    final bound = widget.boundSpace;

    return Container(
      key: const ValueKey('home_private_duo_card'),
      decoration: BoxDecoration(
        color: tokens.surfaceCard,
        borderRadius: BorderRadius.circular(tokens.radiusCard),
        border: Border.all(color: duo.accentBorder.withValues(alpha: 0.7)),
      ),
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Header + 2/2 permanent lock security badge
          Row(
            children: [
              Container(
                width: 32,
                height: 32,
                decoration: BoxDecoration(
                  color: duo.accentSurface,
                  borderRadius: BorderRadius.circular(tokens.radiusSm),
                  border: Border.all(color: duo.accentBorder),
                ),
                child: Icon(
                  Icons.favorite_rounded,
                  size: 16,
                  color: duo.accent,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      bound?.spaceName.isNotEmpty == true
                          ? bound!.spaceName
                          : '私密双人空间',
                      style: CadenceTypography.titleSection(tokens),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    Text(
                      bound != null
                          ? '上次看到这里 · 一键续播'
                          : '2 人专属 · 持久记忆续播',
                      style: CadenceTypography.labelMicro(tokens),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Tooltip(
                message: '第 2 人绑定后配对码立即销毁并永久锁房，仅绑定当前两台设备',
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: duo.accentSurface,
                    borderRadius: BorderRadius.circular(tokens.radiusPill),
                    border: Border.all(color: duo.accentBorder),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.lock_rounded,
                        size: 12,
                        color: duo.accentSoft,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        '2/2 永久锁房',
                        style: CadenceTypography.tabular(
                          CadenceTypography.labelMicro(
                            tokens,
                            color: duo.accentSoft,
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
            _buildBoundContent(tokens, duo, bound)
          else
            _buildUnboundContent(tokens, duo),
        ],
      ),
    );
  }

  Widget _buildBoundContent(
    CadenceTokens tokens,
    CadenceModePalette duo,
    DuoSpaceSummary bound,
  ) {
    final statusColor = bound.partnerWaiting
        ? duo.accent
        : bound.partnerOnline
            ? tokens.semanticSuccess
            : tokens.textMuted;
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
        // Partner status micro-indicator
        Row(
          children: [
            Container(
              width: 7,
              height: 7,
              decoration: BoxDecoration(
                color: statusColor,
                shape: BoxShape.circle,
              ),
            ),
            const SizedBox(width: 7),
            Expanded(
              child: Text(
                statusLabel,
                style: CadenceTypography.labelCaption(
                  tokens,
                  color: tokens.textPrimary,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),

        // Last seen resume snapshot
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: tokens.surfaceInput,
            borderRadius: BorderRadius.circular(tokens.radiusControl),
            border: Border.all(color: tokens.borderSubtle),
          ),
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
                      style: CadenceTypography.bodyCompact(tokens),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  if (bound.hasResumeMedia)
                    Text(
                      CadenceTypography.formatDuration(
                        Duration(milliseconds: bound.lastPosMs),
                      ),
                      style: CadenceTypography.tabular(
                        CadenceTypography.labelCaption(
                          tokens,
                          color: duo.accentSoft,
                        ),
                      ),
                    ),
                ],
              ),
              if (bound.lastEpisodeTitle.isNotEmpty) ...[
                const SizedBox(height: 3),
                Text(
                  '上次看到：${bound.lastEpisodeTitle}',
                  style: CadenceTypography.labelMicro(tokens),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
              if (bound.hasResumeMedia) ...[
                const SizedBox(height: 8),
                ClipRRect(
                  borderRadius: BorderRadius.circular(tokens.radiusPill),
                  child: LinearProgressIndicator(
                    value: progress,
                    minHeight: 3,
                    backgroundColor: tokens.borderDefault,
                    valueColor: AlwaysStoppedAnimation<Color>(duo.accent),
                  ),
                ),
              ],
            ],
          ),
        ),
        if (!bound.isLocked &&
            bound.inviteCode != null &&
            bound.inviteCode!.isNotEmpty) ...[
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: duo.accentSurface,
              borderRadius: BorderRadius.circular(tokens.radiusSm),
              border: Border.all(color: duo.accentBorder),
            ),
            child: Row(
              children: [
                Icon(Icons.vpn_key_rounded, size: 15, color: duo.accentSoft),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '一次性配对码 ${CadenceTypography.formatRoomCode(bound.inviteCode!)}',
                    style: CadenceTypography.tabular(
                      CadenceTypography.bodyCompact(
                        tokens,
                        color: duo.accentSoft,
                      ),
                    ),
                  ),
                ),
                if (widget.onCopyInviteCode != null)
                  TextButton.icon(
                    key: const ValueKey('home_duo_copy_code_btn'),
                    onPressed: widget.onCopyInviteCode,
                    icon: Icon(Icons.copy_rounded, size: 14, color: duo.accent),
                    label: Text(
                      '复制',
                      style: CadenceTypography.labelCaption(
                        tokens,
                        color: duo.accent,
                      ),
                    ),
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
                style: FilledButton.styleFrom(
                  backgroundColor: duo.accent,
                  foregroundColor: tokens.textOnAccent,
                ),
                onPressed: widget.busy ? null : widget.onResumeBoundDuo,
                icon: const Icon(Icons.play_arrow_rounded, size: 18),
                label: const Text('上次看到这里 · 一键续播'),
              ),
            ),
            if (widget.onResetBoundDuo != null) ...[
              const SizedBox(width: 8),
              IconButton(
                tooltip: '新建或更换配对空间',
                onPressed: widget.busy ? null : widget.onResetBoundDuo,
                icon: Icon(
                  Icons.swap_horiz_rounded,
                  size: 18,
                  color: tokens.textSecondary,
                ),
              ),
            ],
          ],
        ),
      ],
    );
  }

  Widget _buildUnboundContent(CadenceTokens tokens, CadenceModePalette duo) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '第 2 人输入 6 位配对码绑定后，配对码立即销毁并永久锁房，杜绝第 3 人误入；自动记住「上次看到这里」进度。',
          style: CadenceTypography.labelCaption(tokens),
        ),
        const SizedBox(height: 14),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            FilledButton.icon(
              key: const ValueKey('home_duo_create_cta'),
              style: FilledButton.styleFrom(
                backgroundColor: duo.accent,
                foregroundColor: tokens.textOnAccent,
              ),
              onPressed: widget.busy ? null : widget.onCreateDuo,
              icon: const Icon(Icons.add_rounded, size: 18),
              label: const Text('创建 2 人私密空间'),
            ),
            OutlinedButton.icon(
              key: const ValueKey('home_duo_toggle_pair_btn'),
              onPressed: widget.busy
                  ? null
                  : () => setState(() => _showPairInput = !_showPairInput),
              icon: const Icon(Icons.vpn_key_rounded, size: 15),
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
                    CadenceTypography.bodyCompact(tokens).copyWith(
                      letterSpacing: 1.8,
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
                style: FilledButton.styleFrom(
                  backgroundColor: _cleanCode.length >= 6
                      ? duo.accent
                      : tokens.surfaceElevated,
                  foregroundColor: _cleanCode.length >= 6
                      ? tokens.textOnAccent
                      : tokens.textSecondary,
                ),
                onPressed: widget.busy || _cleanCode.isEmpty ? null : _submitCode,
                child: const Text('配对'),
              ),
            ],
          ),
        ],
        if (widget.errorText != null) ...[
          const SizedBox(height: 10),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                Icons.error_outline_rounded,
                size: 14,
                color: tokens.semanticDanger,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  widget.errorText!,
                  style: CadenceTypography.labelCaption(
                    tokens,
                    color: tokens.semanticDanger,
                  ),
                ),
              ),
            ],
          ),
        ],
        if (!widget.hasServerUrl && widget.onOpenSyncSettings != null) ...[
          const SizedBox(height: 10),
          _UnconfiguredServerBanner(onConfigure: widget.onOpenSyncSettings!),
        ],
      ],
    );
  }
}

/// Party Room (`PARTY_ROOM`) card featuring Signal Jade micro-accent,
/// 6-char room code join bar with inline error feedback, and 1-tap creation.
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
    final tokens = context.cadence;
    final party = CadenceModePalette.partyRoom;
    final codeReady = _cleanCode.length >= 6;

    return Container(
      key: const ValueKey('home_party_room_card'),
      decoration: BoxDecoration(
        color: tokens.surfaceCard,
        borderRadius: BorderRadius.circular(tokens.radiusCard),
        border: Border.all(color: party.accentBorder.withValues(alpha: 0.65)),
      ),
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 32,
                height: 32,
                decoration: BoxDecoration(
                  color: party.accentSurface,
                  borderRadius: BorderRadius.circular(tokens.radiusSm),
                  border: Border.all(color: party.accentBorder),
                ),
                child: Icon(
                  Icons.groups_rounded,
                  size: 17,
                  color: party.accent,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '好友多人放映厅',
                      style: CadenceTypography.titleSection(tokens),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    Text(
                      '支持 2–16 人 · 房主控场 / 自由协同',
                      style: CadenceTypography.labelMicro(tokens),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            '可复用 6 位邀请码随时入场，支持智能缓冲点名屏障、房主锁房与成员本地暂离一键追平。',
            style: CadenceTypography.labelCaption(tokens),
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
                    CadenceTypography.bodyCompact(tokens).copyWith(
                      letterSpacing: 1.8,
                    ),
                  ),
                  decoration: InputDecoration(
                    hintText: '输入 6 位房间码（如 482 910）',
                    isDense: true,
                    errorText: null,
                    enabledBorder: widget.errorText != null
                        ? OutlineInputBorder(
                            borderRadius: BorderRadius.circular(10),
                            borderSide: BorderSide(color: tokens.semanticDanger),
                          )
                        : null,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              FilledButton(
                key: const ValueKey('home_party_join_btn'),
                style: FilledButton.styleFrom(
                  backgroundColor:
                      codeReady ? party.accent : tokens.surfaceElevated,
                  foregroundColor:
                      codeReady ? tokens.textOnAccent : tokens.textSecondary,
                ),
                onPressed: widget.busy || _cleanCode.isEmpty ? null : _submitJoin,
                child: const Text('加入'),
              ),
            ],
          ),
          if (widget.errorText != null) ...[
            const SizedBox(height: 8),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  Icons.error_outline_rounded,
                  size: 14,
                  color: tokens.semanticDanger,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    widget.errorText!,
                    style: CadenceTypography.labelCaption(
                      tokens,
                      color: tokens.semanticDanger,
                    ),
                  ),
                ),
              ],
            ),
          ],
          if (widget.activePartyCode != null &&
              widget.activePartyCode!.isNotEmpty) ...[
            const SizedBox(height: 10),
            Container(
              key: const ValueKey('home_party_created_banner'),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: party.accentSurface,
                borderRadius: BorderRadius.circular(tokens.radiusSm),
                border: Border.all(color: party.accentBorder),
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
                          style: CadenceTypography.labelMicro(
                            tokens,
                            color: tokens.textSecondary,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        Text(
                          '房间码 ${CadenceTypography.formatRoomCode(widget.activePartyCode!)}',
                          style: CadenceTypography.tabular(
                            CadenceTypography.bodyCompact(
                              tokens,
                              color: party.accentSoft,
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
                        size: 16,
                        color: party.accent,
                      ),
                    ),
                  if (widget.onReenterParty != null)
                    TextButton(
                      onPressed: widget.busy ? null : widget.onReenterParty,
                      child: Text(
                        '回房',
                        style: CadenceTypography.labelCaption(
                          tokens,
                          color: party.accent,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
          if (!widget.hasServerUrl && widget.onOpenSyncSettings != null) ...[
            const SizedBox(height: 10),
            _UnconfiguredServerBanner(onConfigure: widget.onOpenSyncSettings!),
          ],
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              key: const ValueKey('home_party_create_btn'),
              style: OutlinedButton.styleFrom(
                side: BorderSide(color: party.accentBorder),
                foregroundColor: party.accentSoft,
              ),
              onPressed: widget.busy ? null : _openCreateDialog,
              icon: const Icon(Icons.add_circle_outline_rounded, size: 17),
              label: const Text('创建新放映厅'),
            ),
          ),
        ],
      ),
    );
  }
}

/// Lightweight 3-field Party Room creation dialog with 1-second sensible defaults.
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
    final tokens = context.cadence;
    final party = CadenceModePalette.partyRoom;

    return AlertDialog(
      title: Row(
        children: [
          Icon(Icons.groups_rounded, size: 20, color: party.accent),
          const SizedBox(width: 8),
          Text('创建好友多人放映厅', style: CadenceTypography.titleCard(tokens)),
        ],
      ),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 380),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('房间名称', style: CadenceTypography.labelCaption(tokens)),
            const SizedBox(height: 6),
            TextField(
              controller: _nameCtrl,
              decoration: const InputDecoration(
                hintText: '输入放映厅名称',
                isDense: true,
              ),
            ),
            const SizedBox(height: 16),
            Text('人数上限', style: CadenceTypography.labelCaption(tokens)),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [4, 8, 12, 16].map((count) {
                final selected = _maxMembers == count;
                return ChoiceChip(
                  selected: selected,
                  label: Text(
                    '$count 人',
                    style: CadenceTypography.tabular(
                      CadenceTypography.labelCaption(
                        tokens,
                        color: selected ? tokens.textOnAccent : tokens.textPrimary,
                      ),
                    ),
                  ),
                  selectedColor: party.accent,
                  backgroundColor: tokens.surfaceInput,
                  side: BorderSide(
                    color: selected ? party.accent : tokens.borderSubtle,
                  ),
                  onSelected: (_) => setState(() => _maxMembers = count),
                );
              }).toList(),
            ),
            const SizedBox(height: 16),
            Text('初始控场模式', style: CadenceTypography.labelCaption(tokens)),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: _ModeOptionTile(
                    key: const ValueKey('party_create_mode_host_only'),
                    title: '房主控场',
                    subtitle: '成员暂停自动暂离',
                    selected: _controlMode == 'HOST_ONLY',
                    accent: party.accent,
                    onTap: () => setState(() => _controlMode = 'HOST_ONLY'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _ModeOptionTile(
                    key: const ValueKey('party_create_mode_co_control'),
                    title: '自由协同',
                    subtitle: '全员可同步暂停',
                    selected: _controlMode == 'CO_CONTROL',
                    accent: party.accent,
                    onTap: () => setState(() => _controlMode = 'CO_CONTROL'),
                  ),
                ),
              ],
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
          style: FilledButton.styleFrom(
            backgroundColor: party.accent,
            foregroundColor: tokens.textOnAccent,
          ),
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

class _ModeOptionTile extends StatelessWidget {
  final String title;
  final String subtitle;
  final bool selected;
  final Color accent;
  final VoidCallback onTap;

  const _ModeOptionTile({
    super.key,
    required this.title,
    required this.subtitle,
    required this.selected,
    required this.accent,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final tokens = context.cadence;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(tokens.radiusSm),
      child: Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: selected ? accent.withValues(alpha: 0.14) : tokens.surfaceInput,
          borderRadius: BorderRadius.circular(tokens.radiusSm),
          border: Border.all(
            color: selected ? accent : tokens.borderSubtle,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: CadenceTypography.bodyCompact(
                tokens,
                color: selected ? accent : tokens.textPrimary,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              subtitle,
              style: CadenceTypography.labelMicro(tokens),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ),
      ),
    );
  }
}

/// Optional relay server & nickname dialog tucked behind the top connection capsule
/// so Solo viewing stays completely uncluttered.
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
    final tokens = context.cadence;
    return AlertDialog(
      title: Text('同步中转服与昵称设置', style: CadenceTypography.titleCard(tokens)),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 400),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '仅私密双人与好友多人放映厅需要此地址；单人本地独看完全独立离线运行。',
              style: CadenceTypography.labelCaption(tokens),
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

class _UnconfiguredServerBanner extends StatelessWidget {
  final VoidCallback onConfigure;

  const _UnconfiguredServerBanner({required this.onConfigure});

  @override
  Widget build(BuildContext context) {
    final tokens = context.cadence;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      decoration: BoxDecoration(
        color: tokens.surfaceInput,
        borderRadius: BorderRadius.circular(tokens.radiusSm),
        border: Border.all(color: tokens.borderSubtle),
      ),
      child: Row(
        children: [
          Icon(
            Icons.cloud_off_rounded,
            size: 14,
            color: tokens.textMuted,
          ),
          const SizedBox(width: 7),
          Expanded(
            child: Text(
              '未配置同步中转服（单人本地播放不受影响）',
              style: CadenceTypography.labelMicro(tokens),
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
