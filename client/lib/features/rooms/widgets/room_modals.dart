import 'package:flutter/services.dart';

import '../../../core/protocol/ws_models.dart';
import '../../../theme/apple_hig_widgets.dart';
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
  final String?
      controlMode; // null for duoPrivate; CO_CONTROL | HOST_ONLY for partyRoom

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
    final isParty = _mode == SessionMode.partyRoom;
    return _RoomForm(
      title: '创建房间',
      submit: FilledButton(
        key: const ValueKey('create_room_submit_btn'),
        onPressed: _submit,
        child: const Text('创建并进入'),
      ),
      children: [
        AppleSlidingSegmentedControl<SessionMode>(
          key: const ValueKey('create_room_mode_segmented'),
          expand: true,
          groupValue: _mode,
          onValueChanged: (mode) => setState(() {
            _mode = mode;
            _validationError = null;
          }),
          children: const {
            SessionMode.duoPrivate:
                Text('情侣房', key: ValueKey('create_room_mode_duo')),
            SessionMode.partyRoom:
                Text('多人房', key: ValueKey('create_room_mode_party')),
          },
        ),
        const SizedBox(height: 14),
        AppleGroupedSection(
          footer:
              isParty ? '邀请码可重复使用。房主可以管理房间和移交主持人。' : '仅限两人。配对后自动锁房，邀请码随即失效。',
          children: [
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
                filled: false,
                labelText: '房间名（可选）',
                hintText: isParty ? '留空使用默认多人房名' : '留空使用默认情侣房名',
                counterText: '',
              ),
            ),
            if (isParty)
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
                  filled: false,
                  labelText: '房间描述（可选）',
                  hintText: '写一句简介或看片/追漫主题',
                  counterText: '',
                ),
              ),
            TextField(
              key: const ValueKey('create_room_nickname_input'),
              controller: _nicknameCtrl,
              onSubmitted: (_) => _submit(),
              decoration: const InputDecoration(
                filled: false,
                labelText: '你的昵称',
                hintText: '输入显示昵称',
              ),
            ),
          ],
        ),
        if (isParty) ...[
          const SizedBox(height: 16),
          AppleGroupedSection(
            header: '人数上限',
            children: [
              Padding(
                padding: const EdgeInsets.all(8),
                child: AppleSlidingSegmentedControl<int>(
                  expand: true,
                  groupValue: _maxMembers,
                  onValueChanged: (count) =>
                      setState(() => _maxMembers = count),
                  children: {
                    for (final count in [4, 8, 12, 16])
                      count: Text('$count 人',
                          key: ValueKey('create_room_max_$count')),
                  },
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          AppleGroupedSection(
            header: '操作模式',
            footer: _controlMode == 'HOST_ONLY'
                ? '房主或主持人统一控场，其他成员暂停或翻页仅影响本地。'
                : '所有在线成员均可控制进度、选集与切话。',
            children: [
              Padding(
                padding: const EdgeInsets.all(8),
                child: AppleSlidingSegmentedControl<String>(
                  key: const ValueKey('create_room_control_mode_segmented'),
                  expand: true,
                  groupValue: _controlMode,
                  onValueChanged: (mode) => setState(() => _controlMode = mode),
                  children: const {
                    'CO_CONTROL': Text('共同操作',
                        key: ValueKey('create_room_mode_co_control')),
                    'HOST_ONLY': Text('主持人模式',
                        key: ValueKey('create_room_mode_host_only')),
                  },
                ),
              ),
            ],
          ),
        ],
        if (_validationError != null) ...[
          const SizedBox(height: 12),
          Text(
            _validationError!,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        ],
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
    return _RoomForm(
      title: '加入房间',
      submit: FilledButton(
        key: const ValueKey('join_room_submit_btn'),
        onPressed: _normalizedCode.isEmpty ? null : _submit,
        child: const Text('加入房间'),
      ),
      children: [
        AppleGroupedSection(
          children: [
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
                filled: false,
                labelText: '6 位邀请码 / 房间码',
                hintText: '482 910',
              ),
            ),
            TextField(
              key: const ValueKey('join_room_nickname_input'),
              controller: _nicknameCtrl,
              onSubmitted: (_) => _submit(),
              decoration: const InputDecoration(
                filled: false,
                labelText: '你的昵称',
                hintText: '输入显示昵称',
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _RoomForm extends StatelessWidget {
  final String title;
  final List<Widget> children;
  final Widget submit;

  const _RoomForm({
    required this.title,
    required this.children,
    required this.submit,
  });

  @override
  Widget build(BuildContext context) {
    final wide = isCadenceDialogViewport(context);
    final form = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Flexible(
          child: SingleChildScrollView(
            padding: const EdgeInsets.only(bottom: 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                AppleSheetHeader(title: title, showGrabber: false),
                const SizedBox(height: 14),
                ...children,
              ],
            ),
          ),
        ),
        Row(
          children: [
            Expanded(
              child: TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('取消'),
              ),
            ),
            Expanded(child: submit),
          ],
        ),
      ],
    );
    if (!wide) return form;
    return Dialog(
      backgroundColor: Theme.of(context).colorScheme.surface,
      child: SizedBox(
        width: 460,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 6, 20, 16),
          child: form,
        ),
      ),
    );
  }
}
