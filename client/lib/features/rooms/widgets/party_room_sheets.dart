import '../../../core/protocol/ws_models.dart';
import '../../../theme/cadence_theme.dart';
import '../../../theme/material_compat.dart';

/// Shared member row descriptor used by both Video (`WatchPage`) and Comic
/// (`ComicReaderPage`) Party Room management panels.
@immutable
class PartyRoomMemberItem {
  final String deviceId;
  final String nickname;
  final String colorHex;
  final bool isOnline;
  final String statusLabel;
  final bool isOwner;
  final bool isPresenter;
  final String? secondaryRoleLabel; // e.g. '时间基准' or '领读'

  const PartyRoomMemberItem({
    required this.deviceId,
    required this.nickname,
    required this.colorHex,
    required this.isOnline,
    required this.statusLabel,
    this.isOwner = false,
    this.isPresenter = false,
    this.secondaryRoleLabel,
  });
}

enum PartyManageTab { members, settings }

/// Adaptive non-blocking Party Room management panel (340dp desktop side drawer
/// or mobile safe bottom sheet) unifying:
/// - Online member roster with 房主 / 主持人 badges
/// - Presenter handover (`transferPresenter`) and owner reclaim
/// - Owner-only Room Settings editor (`spaceName`, `description`, `controlMode`, lock)
class PartyRoomManagementPanel extends StatefulWidget {
  final String roomName;
  final String roomDescription;
  final String controlMode;
  final bool isLocked;
  final String? inviteCode;
  final String ownerId;
  final String presenterId;
  final String myDeviceId;
  final bool isOwner;
  final bool isPresenter;
  final bool canManageRoom;
  final bool canTransferPresenter;
  final List<PartyRoomMemberItem> members;
  final bool isSidePanel;
  final PartyManageTab initialTab;
  final VoidCallback onClose;
  final VoidCallback? onCopyInviteCode;
  final void Function({
    String? spaceName,
    String? description,
    String? controlMode,
  })? onUpdateRoomSettings;
  final VoidCallback? onToggleRoomLock;
  final ValueChanged<String>? onTransferPresenter;

  const PartyRoomManagementPanel({
    super.key,
    required this.roomName,
    required this.roomDescription,
    required this.controlMode,
    required this.isLocked,
    required this.ownerId,
    required this.presenterId,
    required this.myDeviceId,
    required this.isOwner,
    required this.isPresenter,
    required this.canManageRoom,
    required this.canTransferPresenter,
    required this.members,
    required this.onClose,
    this.inviteCode,
    this.isSidePanel = true,
    this.initialTab = PartyManageTab.members,
    this.onCopyInviteCode,
    this.onUpdateRoomSettings,
    this.onToggleRoomLock,
    this.onTransferPresenter,
  });

  @override
  State<PartyRoomManagementPanel> createState() =>
      _PartyRoomManagementPanelState();
}

class _PartyRoomManagementPanelState extends State<PartyRoomManagementPanel> {
  late PartyManageTab _tab;
  late TextEditingController _nameCtrl;
  late TextEditingController _descCtrl;
  late String _draftControlMode;
  String? _validationError;

  @override
  void initState() {
    super.initState();
    _tab = widget.canManageRoom ? widget.initialTab : PartyManageTab.members;
    _nameCtrl = TextEditingController(text: widget.roomName);
    _descCtrl = TextEditingController(text: widget.roomDescription);
    _draftControlMode = widget.controlMode;
  }

  @override
  void didUpdateWidget(covariant PartyRoomManagementPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.canManageRoom && _tab == PartyManageTab.settings) {
      _tab = PartyManageTab.members;
    }
    if (oldWidget.roomName != widget.roomName &&
        _nameCtrl.text == oldWidget.roomName) {
      _nameCtrl.text = widget.roomName;
    }
    if (oldWidget.roomDescription != widget.roomDescription &&
        _descCtrl.text == oldWidget.roomDescription) {
      _descCtrl.text = widget.roomDescription;
    }
    if (oldWidget.controlMode != widget.controlMode &&
        _draftControlMode == oldWidget.controlMode) {
      _draftControlMode = widget.controlMode;
    }
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _descCtrl.dispose();
    super.dispose();
  }

  void _saveSettings() {
    final name = roomText(_nameCtrl.text, 40);
    if (name == null || name.isEmpty) {
      setState(() => _validationError = '房间名需为 1–40 字纯文本，不含链接或换行');
      return;
    }
    final desc = roomText(_descCtrl.text, 160);
    if (desc == null) {
      setState(() => _validationError = '房间描述需为 160 字以内纯文本，不含链接或换行');
      return;
    }
    setState(() => _validationError = null);
    widget.onUpdateRoomSettings?.call(
      spaceName: name,
      description: desc,
      controlMode: _draftControlMode,
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final extraBottom = cadenceExtraBottomClearance(context);
    final onlineCount = widget.members.where((m) => m.isOnline).length;

    return Material(
      key: const ValueKey('party_room_management_panel'),
      color: colorScheme.surface,
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: widget.isSidePanel
              ? Border(left: BorderSide(color: colorScheme.outlineVariant))
              : Border(top: BorderSide(color: colorScheme.outlineVariant)),
        ),
        child: SafeArea(
        top: widget.isSidePanel,
        left: !widget.isSidePanel,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (!widget.isSidePanel)
              Center(
                child: Container(
                  margin: const EdgeInsets.only(top: 8, bottom: 2),
                  width: 34,
                  height: 4,
                  decoration: BoxDecoration(
                    color: colorScheme.outlineVariant,
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
              ),
            Padding(
              padding: EdgeInsets.fromLTRB(
                18,
                widget.isSidePanel ? 10 : 4,
                8,
                6,
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          widget.roomName.isNotEmpty
                              ? widget.roomName
                              : '多人房间',
                          style: theme.textTheme.titleMedium,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        Text(
                          '在线 $onlineCount / 共 ${widget.members.length} 人 · ${widget.controlMode == 'HOST_ONLY' ? '主持人模式' : '共同操作'}',
                          style: CadenceTypography.tabular(
                            theme.textTheme.labelSmall ?? const TextStyle(),
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    key: const ValueKey('party_manage_close_btn'),
                    tooltip: '关闭',
                    constraints: const BoxConstraints(
                      minWidth: 48,
                      minHeight: 48,
                    ),
                    onPressed: widget.onClose,
                    icon: const Icon(Icons.close_rounded, size: 20),
                  ),
                ],
              ),
            ),
            if (widget.canManageRoom)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                child: SegmentedButton<PartyManageTab>(
                  key: const ValueKey('party_manage_tabs'),
                  showSelectedIcon: false,
                  style: const ButtonStyle(
                    visualDensity: VisualDensity.compact,
                  ),
                  segments: const [
                    ButtonSegment(
                      value: PartyManageTab.members,
                      label: Text(
                        '成员与主持',
                        key: ValueKey('party_manage_tab_members'),
                      ),
                    ),
                    ButtonSegment(
                      value: PartyManageTab.settings,
                      label: Text(
                        '房间设置',
                        key: ValueKey('party_manage_tab_settings'),
                      ),
                    ),
                  ],
                  selected: {_tab},
                  onSelectionChanged: (sel) => setState(() => _tab = sel.first),
                ),
              ),
            const Divider(height: 1),
            Expanded(
              child: SingleChildScrollView(
                padding: EdgeInsets.fromLTRB(16, 14, 16, 20 + extraBottom),
                child: _tab == PartyManageTab.settings && widget.canManageRoom
                    ? _buildSettingsSection(context)
                    : _buildMembersSection(context),
              ),
            ),
          ],
        ),
      ),
      ),
    );
  }

  Widget _buildMembersSection(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final showReclaim = widget.isOwner &&
        !widget.isPresenter &&
        widget.ownerId.isNotEmpty &&
        widget.onTransferPresenter != null;

    return Column(
      key: const ValueKey('party_members_section'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.roomDescription.isNotEmpty ||
            (widget.inviteCode != null && widget.inviteCode!.isNotEmpty)) ...[
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: colorScheme.surfaceContainer,
              borderRadius: BorderRadius.circular(14),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (widget.roomDescription.isNotEmpty)
                  Text(
                    widget.roomDescription,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colorScheme.onSurface,
                    ),
                  ),
                if (widget.inviteCode != null &&
                    widget.inviteCode!.isNotEmpty &&
                    !widget.isLocked) ...[
                  if (widget.roomDescription.isNotEmpty)
                    const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          '房间码 ${CadenceTypography.formatRoomCode(widget.inviteCode!)}',
                          style: CadenceTypography.tabular(
                            theme.textTheme.labelMedium?.copyWith(
                                  color: colorScheme.primary,
                                  fontWeight: FontWeight.w600,
                                ) ??
                                const TextStyle(),
                          ),
                        ),
                      ),
                      if (widget.onCopyInviteCode != null)
                        TextButton.icon(
                          onPressed: widget.onCopyInviteCode,
                          icon: const Icon(Icons.copy_rounded, size: 15),
                          label: const Text('复制'),
                        ),
                    ],
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 14),
        ],
        if (showReclaim) ...[
          FilledButton.tonalIcon(
            key: const ValueKey('party_reclaim_presenter_btn'),
            onPressed: () => widget.onTransferPresenter!(widget.ownerId),
            icon: const Icon(Icons.settings_backup_restore_rounded, size: 18),
            label: const Text('收回主持人'),
          ),
          const SizedBox(height: 14),
        ],
        if (widget.members.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 20),
            child: Text(
              '等待其他成员加入…',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall,
            ),
          )
        else
          for (var i = 0; i < widget.members.length; i++) ...[
            if (i > 0) const Divider(height: 1),
            _buildMemberRow(context, widget.members[i]),
          ],
      ],
    );
  }

  Widget _buildMemberRow(BuildContext context, PartyRoomMemberItem m) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final avatarBg = CadenceTypography.memberColorFor(m.colorHex);
    final avatarFg =
        avatarBg.computeLuminance() > 0.45 ? Colors.black87 : Colors.white;
    final canHandoverTo = widget.canTransferPresenter &&
        widget.onTransferPresenter != null &&
        m.isOnline &&
        m.deviceId.isNotEmpty &&
        m.deviceId != widget.presenterId &&
        m.deviceId != widget.myDeviceId;

    return Padding(
      key: ValueKey('party_member_row_${m.deviceId}'),
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          CircleAvatar(
            radius: 17,
            backgroundColor: avatarBg,
            foregroundColor: avatarFg,
            child: Text(
              m.nickname.isNotEmpty ? m.nickname.characters.first : '友',
              style: const TextStyle(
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
                  spacing: 5,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      m.deviceId == widget.myDeviceId
                          ? '${m.nickname}（我）'
                          : m.nickname,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    if (m.isOwner)
                      _MemberBadge(
                        key: ValueKey('member_badge_owner_${m.deviceId}'),
                        label: '房主',
                        background: colorScheme.primaryContainer,
                        foreground: colorScheme.onPrimaryContainer,
                      ),
                    if (m.isPresenter)
                      _MemberBadge(
                        key: ValueKey('member_badge_presenter_${m.deviceId}'),
                        label: '主持人',
                        background: colorScheme.secondaryContainer,
                        foreground: colorScheme.onSecondaryContainer,
                      ),
                    if (m.secondaryRoleLabel != null &&
                        m.secondaryRoleLabel!.isNotEmpty)
                      _MemberBadge(
                        label: m.secondaryRoleLabel!,
                        background: colorScheme.surfaceContainerHigh,
                        foreground: colorScheme.onSurfaceVariant,
                      ),
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  m.statusLabel,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          if (canHandoverTo) ...[
            const SizedBox(width: 6),
            TextButton(
              key: ValueKey('party_transfer_presenter_${m.deviceId}'),
              onPressed: () => widget.onTransferPresenter!(m.deviceId),
              style: TextButton.styleFrom(
                minimumSize: const Size(0, 36),
                padding: const EdgeInsets.symmetric(horizontal: 10),
              ),
              child: const Text('移交主持人'),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildSettingsSection(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Column(
      key: const ValueKey('party_room_settings_section'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          key: const ValueKey('party_settings_name_input'),
          controller: _nameCtrl,
          maxLength: 40,
          onChanged: (_) {
            if (_validationError != null) {
              setState(() => _validationError = null);
            }
          },
          decoration: const InputDecoration(
            labelText: '房间名',
            hintText: '输入 1–40 字房间名称',
            counterText: '',
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          key: const ValueKey('party_settings_desc_input'),
          controller: _descCtrl,
          maxLength: 160,
          maxLines: 2,
          onChanged: (_) {
            if (_validationError != null) {
              setState(() => _validationError = null);
            }
          },
          decoration: const InputDecoration(
            labelText: '房间描述（可选）',
            hintText: '简介或主题说明，留空可清除描述',
            counterText: '',
          ),
        ),
        const SizedBox(height: 16),
        Text('操作模式', style: theme.textTheme.labelLarge),
        const SizedBox(height: 8),
        SegmentedButton<String>(
          key: const ValueKey('party_settings_control_mode_segmented'),
          showSelectedIcon: false,
          segments: const [
            ButtonSegment<String>(
              value: 'CO_CONTROL',
              icon: Icon(Icons.sync_alt_rounded, size: 16),
              label: Text(
                '共同操作',
                key: ValueKey('party_settings_mode_co'),
              ),
            ),
            ButtonSegment<String>(
              value: 'HOST_ONLY',
              icon: Icon(Icons.shield_outlined, size: 16),
              label: Text(
                '主持人模式',
                key: ValueKey('party_settings_mode_host'),
              ),
            ),
          ],
          selected: {_draftControlMode},
          onSelectionChanged: (sel) =>
              setState(() => _draftControlMode = sel.first),
        ),
        const SizedBox(height: 8),
        Text(
          _draftControlMode == 'HOST_ONLY'
              ? '仅房主与当前主持人可控场，其他成员暂停或翻页仅影响本地。'
              : '所有在线成员均可共同控制进度、换片与切话。',
          style: theme.textTheme.bodySmall?.copyWith(
            color: colorScheme.onSurfaceVariant,
          ),
        ),
        if (widget.onToggleRoomLock != null) ...[
          const SizedBox(height: 12),
          SwitchListTile(
            key: const ValueKey('party_settings_lock_switch'),
            contentPadding: EdgeInsets.zero,
            title: const Text('锁定房间'),
            subtitle: const Text('开启后禁止新成员通过邀请码加入'),
            value: widget.isLocked,
            onChanged: (_) => widget.onToggleRoomLock!(),
          ),
        ],
        if (_validationError != null) ...[
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: colorScheme.errorContainer,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Text(
              _validationError!,
              style: theme.textTheme.bodySmall?.copyWith(
                color: colorScheme.onErrorContainer,
              ),
            ),
          ),
        ],
        const SizedBox(height: 16),
        FilledButton(
          key: const ValueKey('party_settings_save_btn'),
          onPressed: _saveSettings,
          child: const Text('保存设置'),
        ),
      ],
    );
  }
}

class _MemberBadge extends StatelessWidget {
  final String label;
  final Color background;
  final Color foreground;

  const _MemberBadge({
    super.key,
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
              fontSize: 10.5,
            ),
      ),
    );
  }
}
