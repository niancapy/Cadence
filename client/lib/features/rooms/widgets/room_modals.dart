import 'package:flutter/services.dart';

import '../../../core/protocol/ws_models.dart';
import '../../../theme/cadence_theme.dart';
import '../../../theme/material_compat.dart';
import '../../home/widgets/space_cards.dart' show isCadenceDialogViewport;

/// Configuration result returned by [CreateRoomDialog].
@immutable
class CreateRoomConfig {
  final SessionMode mode;
  final String spaceName;
  final String description;
  final String nickname;
  final int maxMembers;
  final String? controlMode; // null for duoPrivate; CO_CONTROL | HOST_ONLY for partyRoom

  const CreateRoomConfig({
    required this.mode,
    required this.spaceName,
    this.description = '',
    required this.nickname,
    this.maxMembers = 8,
    this.controlMode,
  });
}

/// Configuration result returned by [JoinRoomDialog].
@immutable
class JoinRoomConfig {
  final String code;
  final String nickname;

  const JoinRoomConfig({
    required this.code,
    required this.nickname,
  });
}

/// Progressive-disclosure dialog / sheet for creating either a 情侣房
/// (`DUO_PRIVATE`) or a 多人房 (`PARTY_ROOM`).
class CreateRoomDialog extends StatefulWidget {
  final String initialNickname;
  final SessionMode initialMode;

  const CreateRoomDialog({
    super.key,
    required this.initialNickname,
    this.initialMode = SessionMode.duoPrivate,
  });

  @override
  State<CreateRoomDialog> createState() => _CreateRoomDialogState();
}

class _CreateRoomDialogState extends State<CreateRoomDialog> {
  late SessionMode _mode;
  late final TextEditingController _nameCtrl;
  final _descCtrl = TextEditingController();
  late final TextEditingController _nicknameCtrl;
  int _maxMembers = 8;
  String _controlMode = 'CO_CONTROL';
  String? _validationError;

  @override
  void initState() {
    super.initState();
    _mode = widget.initialMode == SessionMode.partyRoom
        ? SessionMode.partyRoom
        : SessionMode.duoPrivate;
    _nameCtrl = TextEditingController();
    _nicknameCtrl = TextEditingController(text: widget.initialNickname);
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _descCtrl.dispose();
    _nicknameCtrl.dispose();
    super.dispose();
  }

  void _submit() {
    final rawName = _nameCtrl.text.trim();
    final rawDesc = _mode == SessionMode.partyRoom ? _descCtrl.text.trim() : '';
    final validatedName = roomText(rawName, 40);
    if (validatedName == null) {
      setState(() => _validationError = '房间名需为 40 字以内的纯文本，不能包含链接或换行');
      return;
    }
    final validatedDesc = roomText(rawDesc, 160);
    if (validatedDesc == null) {
      setState(() => _validationError = '房间描述需为 160 字以内的纯文本，不能包含链接或换行');
      return;
    }
    final nick = _nicknameCtrl.text.trim();
    Navigator.of(context).pop(
      CreateRoomConfig(
        mode: _mode,
        spaceName: validatedName,
        description: validatedDesc,
        nickname: nick.isEmpty ? widget.initialNickname : nick,
        maxMembers: _mode == SessionMode.duoPrivate ? 2 : _maxMembers,
        controlMode: _mode == SessionMode.partyRoom ? _controlMode : null,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isWide = isCadenceDialogViewport(context);
    final isParty = _mode == SessionMode.partyRoom;

    final body = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (!isWide) ...[
          Text('创建房间', style: theme.textTheme.titleLarge),
          const SizedBox(height: 14),
        ],
        SizedBox(
          width: double.infinity,
          child: SegmentedButton<SessionMode>(
            key: const ValueKey('create_room_mode_segmented'),
            showSelectedIcon: false,
            segments: const [
              ButtonSegment<SessionMode>(
                value: SessionMode.duoPrivate,
                icon: Icon(Icons.favorite_outline_rounded, size: 16),
                label: Text(
                  '情侣房',
                  key: ValueKey('create_room_mode_duo'),
                ),
              ),
              ButtonSegment<SessionMode>(
                value: SessionMode.partyRoom,
                icon: Icon(Icons.groups_outlined, size: 16),
                label: Text(
                  '多人房',
                  key: ValueKey('create_room_mode_party'),
                ),
              ),
            ],
            selected: {_mode},
            onSelectionChanged: (sel) {
              setState(() {
                _mode = sel.first;
                _validationError = null;
              });
            },
          ),
        ),
        const SizedBox(height: 10),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
          decoration: BoxDecoration(
            color: isParty
                ? colorScheme.secondaryContainer.withValues(alpha: 0.65)
                : colorScheme.tertiaryContainer.withValues(alpha: 0.65),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Text(
            isParty
                ? '邀请码可复用，支持多人共同加入，房主可随时管理设置与移交主持人。'
                : '默认双人专属，成团即锁房并销毁邀请码，含专属亲密互动。',
            style: theme.textTheme.bodySmall?.copyWith(
              color: isParty
                  ? colorScheme.onSecondaryContainer
                  : colorScheme.onTertiaryContainer,
            ),
          ),
        ),
        const SizedBox(height: 16),
        TextField(
          key: const ValueKey('create_room_name_input'),
          controller: _nameCtrl,
          maxLength: 40,
          onChanged: (_) {
            if (_validationError != null) {
              setState(() => _validationError = null);
            }
          },
          decoration: InputDecoration(
            labelText: '房间名（可选）',
            hintText: isParty ? '留空使用默认多人房名' : '留空使用默认情侣房名',
            counterText: '',
          ),
        ),
        if (isParty) ...[
          const SizedBox(height: 12),
          TextField(
            key: const ValueKey('create_room_desc_input'),
            controller: _descCtrl,
            maxLength: 160,
            onChanged: (_) {
              if (_validationError != null) {
                setState(() => _validationError = null);
              }
            },
            decoration: const InputDecoration(
              labelText: '房间描述（可选）',
              hintText: '写一句简介或看片/追漫主题',
              counterText: '',
            ),
          ),
        ],
        const SizedBox(height: 12),
        TextField(
          key: const ValueKey('create_room_nickname_input'),
          controller: _nicknameCtrl,
          onSubmitted: (_) => _submit(),
          decoration: const InputDecoration(
            labelText: '你的昵称',
            hintText: '输入显示昵称',
          ),
        ),
        if (isParty) ...[
          const SizedBox(height: 16),
          Text('人数上限', style: theme.textTheme.labelLarge),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [4, 8, 12, 16].map((count) {
              return ChoiceChip(
                key: ValueKey('create_room_max_$count'),
                selected: _maxMembers == count,
                label: Text('$count 人'),
                onSelected: (_) => setState(() => _maxMembers = count),
              );
            }).toList(),
          ),
          const SizedBox(height: 16),
          Text('操作模式', style: theme.textTheme.labelLarge),
          const SizedBox(height: 8),
          SizedBox(
            width: double.infinity,
            child: SegmentedButton<String>(
              key: const ValueKey('create_room_control_mode_segmented'),
              showSelectedIcon: false,
              segments: const [
                ButtonSegment<String>(
                  value: 'CO_CONTROL',
                  icon: Icon(Icons.sync_alt_rounded, size: 16),
                  label: Text(
                    '共同操作',
                    key: ValueKey('create_room_mode_co_control'),
                  ),
                ),
                ButtonSegment<String>(
                  value: 'HOST_ONLY',
                  icon: Icon(Icons.shield_outlined, size: 16),
                  label: Text(
                    '主持人模式',
                    key: ValueKey('create_room_mode_host_only'),
                  ),
                ),
              ],
              selected: {_controlMode},
              onSelectionChanged: (sel) =>
                  setState(() => _controlMode = sel.first),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            _controlMode == 'HOST_ONLY'
                ? '由房主或当前主持人统一控制进度与换片，其他成员暂停或翻页仅影响本地。'
                : '所有在线成员均可共同控制播放进度、选集与切话。',
            style: theme.textTheme.bodySmall?.copyWith(
              color: colorScheme.onSurfaceVariant,
            ),
          ),
        ],
        if (_validationError != null) ...[
          const SizedBox(height: 12),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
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
        if (!isWide) ...[
          const SizedBox(height: 20),
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('取消'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: FilledButton(
                  key: const ValueKey('create_room_submit_btn'),
                  onPressed: _submit,
                  child: const Text('创建并进入'),
                ),
              ),
            ],
          ),
        ],
      ],
    );

    if (!isWide) return SingleChildScrollView(child: body);

    return AlertDialog(
      title: const Text('创建房间'),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: SingleChildScrollView(child: body),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          key: const ValueKey('create_room_submit_btn'),
          onPressed: _submit,
          child: const Text('创建并进入'),
        ),
      ],
    );
  }
}

/// Unified progressive-disclosure dialog / sheet for joining any room by its
/// 6-character invite code (automatically distinguishes 情侣房 vs 多人房).
class JoinRoomDialog extends StatefulWidget {
  final String initialNickname;

  const JoinRoomDialog({
    super.key,
    required this.initialNickname,
  });

  @override
  State<JoinRoomDialog> createState() => _JoinRoomDialogState();
}

class _JoinRoomDialogState extends State<JoinRoomDialog> {
  final _codeCtrl = TextEditingController();
  late final TextEditingController _nicknameCtrl;

  String get _normalizedCode =>
      _codeCtrl.text.replaceAll(RegExp(r'\s+'), '').toUpperCase();

  @override
  void initState() {
    super.initState();
    _nicknameCtrl = TextEditingController(text: widget.initialNickname);
  }

  @override
  void dispose() {
    _codeCtrl.dispose();
    _nicknameCtrl.dispose();
    super.dispose();
  }

  void _submit() {
    if (_normalizedCode.isEmpty) return;
    final nick = _nicknameCtrl.text.trim();
    Navigator.of(context).pop(
      JoinRoomConfig(
        code: _normalizedCode,
        nickname: nick.isEmpty ? widget.initialNickname : nick,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isWide = isCadenceDialogViewport(context);

    final body = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (!isWide) ...[
          Text('加入房间', style: theme.textTheme.titleLarge),
          const SizedBox(height: 14),
        ],
        TextField(
          key: const ValueKey('join_room_code_input'),
          controller: _codeCtrl,
          autofocus: true,
          onChanged: (_) => setState(() {}),
          onSubmitted: (_) => _submit(),
          textCapitalization: TextCapitalization.characters,
          inputFormatters: [
            FilteringTextInputFormatter.allow(RegExp(r'[A-Za-z0-9 ]')),
            LengthLimitingTextInputFormatter(9),
          ],
          style: CadenceTypography.tabular(
            (theme.textTheme.titleMedium ?? const TextStyle()).copyWith(
              letterSpacing: 2.2,
            ),
          ),
          decoration: const InputDecoration(
            labelText: '6 位邀请码 / 房间码',
            hintText: '482 910',
          ),
        ),
        const SizedBox(height: 14),
        TextField(
          key: const ValueKey('join_room_nickname_input'),
          controller: _nicknameCtrl,
          onSubmitted: (_) => _submit(),
          decoration: const InputDecoration(
            labelText: '你的昵称',
            hintText: '输入显示昵称',
          ),
        ),
        if (!isWide) ...[
          const SizedBox(height: 20),
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('取消'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: FilledButton(
                  key: const ValueKey('join_room_submit_btn'),
                  onPressed: _normalizedCode.isEmpty ? null : _submit,
                  child: const Text('加入房间'),
                ),
              ),
            ],
          ),
        ],
      ],
    );

    if (!isWide) return SingleChildScrollView(child: body);

    return AlertDialog(
      title: const Text('加入房间'),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 380),
        child: SingleChildScrollView(child: body),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          key: const ValueKey('join_room_submit_btn'),
          onPressed: _normalizedCode.isEmpty ? null : _submit,
          child: const Text('加入房间'),
        ),
      ],
    );
  }
}
