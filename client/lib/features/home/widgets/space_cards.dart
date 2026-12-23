import 'package:flutter/services.dart';

import '../../../theme/cadence_theme.dart';
import '../../../theme/material_compat.dart';
import 'mihon_poster_card.dart';

/// Persisted/session preview for a bound Private Duo space.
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
  final bool isComic;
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
    this.isComic = false,
    this.lastPosMs = 0,
    this.totalDurationMs = 0,
    this.inviteCode,
  });

  bool get hasResumeMedia => lastMediaTitle.isNotEmpty;
}

/// Configuration result returned by the Duo space creation dialog.
@immutable
class DuoCreateConfig {
  final String spaceName;
  final String nickname;

  const DuoCreateConfig({
    required this.spaceName,
    required this.nickname,
  });
}

/// Result returned by invite-code join dialog.
@immutable
class SpaceJoinConfig {
  final String code;
  final String nickname;

  const SpaceJoinConfig({
    required this.code,
    required this.nickname,
  });
}

/// Configuration result returned by the Party Room creation dialog.
@immutable
class PartyCreateConfig {
  final String spaceName;
  final String nickname;
  final int maxMembers;
  final String initialControlMode; // HOST_ONLY | CO_CONTROL

  const PartyCreateConfig({
    required this.spaceName,
    this.nickname = '',
    required this.maxMembers,
    required this.initialControlMode,
  });
}

/// True when the viewport is large enough in BOTH width and height for a
/// centered Material 3 dialog (desktop/tablet). Phone landscape (e.g. 844x390)
/// falls back to a safe scrollable modal bottom sheet to avoid cramping.
bool isCadenceDialogViewport(BuildContext context) {
  final size = MediaQuery.sizeOf(context);
  return size.width >= 680 && size.height >= 500;
}

/// Opens a centered Material 3 dialog on desktop or rounded modal bottom sheet
/// on narrow/short screens for progressive-disclosure forms.
Future<T?> showCadenceFormModal<T>({
  required BuildContext context,
  required WidgetBuilder builder,
}) {
  if (isCadenceDialogViewport(context)) {
    return showDialog<T>(
      context: context,
      builder: builder,
    );
  }
  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (sheetCtx) {
      final size = MediaQuery.sizeOf(sheetCtx);
      final extraBottom = cadenceExtraBottomClearance(sheetCtx);
      return ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: size.height * 0.90,
        ),
        child: SafeArea(
          top: false,
          child: Padding(
            padding: EdgeInsets.fromLTRB(20, 4, 20, 20 + extraBottom),
            child: builder(sheetCtx),
          ),
        ),
      );
    },
  );
}

/// Spacious, serene Private Duo card with progressive-disclosure modals.
/// Never stacks raw form fields directly on the main canvas.
class PrivateDuoCard extends StatelessWidget {
  final DuoSpaceSummary? boundSpace;
  final bool busy;
  final String? errorText;
  final String defaultNickname;
  final ValueChanged<DuoCreateConfig> onCreateDuo;
  final ValueChanged<SpaceJoinConfig> onJoinDuoByCode;
  final VoidCallback? onResumeBoundDuo;
  final VoidCallback? onResetBoundDuo;
  final VoidCallback? onCopyInviteCode;

  const PrivateDuoCard({
    super.key,
    required this.boundSpace,
    required this.busy,
    required this.defaultNickname,
    required this.onCreateDuo,
    required this.onJoinDuoByCode,
    this.errorText,
    this.onResumeBoundDuo,
    this.onResetBoundDuo,
    this.onCopyInviteCode,
  });

  Future<void> _openCreateModal(BuildContext context) async {
    final config = await showCadenceFormModal<DuoCreateConfig>(
      context: context,
      builder: (_) => DuoCreateDialog(initialNickname: defaultNickname),
    );
    if (config != null) {
      onCreateDuo(config);
    }
  }

  Future<void> _openJoinModal(BuildContext context) async {
    final config = await showCadenceFormModal<SpaceJoinConfig>(
      context: context,
      builder: (_) => SpaceJoinDialog(
        isDuo: true,
        initialNickname: defaultNickname,
      ),
    );
    if (config != null) {
      onJoinDuoByCode(config);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final bound = boundSpace;

    final isCompact = MediaQuery.sizeOf(context).width < 480;

    return Container(
      key: const ValueKey('home_private_duo_card'),
      padding: EdgeInsets.all(isCompact ? 18 : 24),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(18),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: colorScheme.tertiaryContainer,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(
                  Icons.favorite_outline_rounded,
                  size: 22,
                  color: colorScheme.onTertiaryContainer,
                ),
              ),
              const Spacer(),
              if (bound != null && bound.isLocked)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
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
                        '已锁房',
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: colorScheme.onTertiaryContainer,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
          const SizedBox(height: 20),
          Text(
            bound?.spaceName.isNotEmpty == true ? bound!.spaceName : '私密双人空间',
            style: theme.textTheme.titleLarge,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          const SizedBox(height: 6),
          Text(
            '两人专属同看空间，支持影视与漫画，配对后永久锁房',
            style: theme.textTheme.bodyMedium?.copyWith(
              color: colorScheme.onSurfaceVariant,
            ),
          ),
          if (bound != null) ...[
            const SizedBox(height: 20),
            _DuoResumeStrip(
              bound: bound,
              busy: busy,
              onResume: onResumeBoundDuo,
              onCopyInviteCode: onCopyInviteCode,
            ),
          ],
          if (errorText != null) ...[
            const SizedBox(height: 16),
            _InlineErrorMessage(message: errorText!),
          ],
          const SizedBox(height: 24),
          if (bound != null)
            Row(
              children: [
                Expanded(
                  child: FilledButton(
                    key: const ValueKey('home_duo_resume_cta'),
                    onPressed: busy ? null : onResumeBoundDuo,
                    child: Text(bound.isComic ? '继续上次阅读' : '继续上次观看'),
                  ),
                ),
                if (onResetBoundDuo != null) ...[
                  const SizedBox(width: 12),
                  OutlinedButton(
                    onPressed: busy ? null : onResetBoundDuo,
                    child: const Text('更换空间'),
                  ),
                ],
              ],
            )
          else
            Row(
              children: [
                Expanded(
                  child: FilledButton(
                    key: const ValueKey('home_duo_create_cta'),
                    onPressed: busy ? null : () => _openCreateModal(context),
                    child: const Text('创建空间'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: OutlinedButton(
                    key: const ValueKey('home_duo_join_btn'),
                    onPressed: busy ? null : () => _openJoinModal(context),
                    child: const Text('输入邀请码'),
                  ),
                ),
              ],
            ),
        ],
      ),
    );
  }
}

class _DuoResumeStrip extends StatelessWidget {
  final DuoSpaceSummary bound;
  final bool busy;
  final VoidCallback? onResume;
  final VoidCallback? onCopyInviteCode;

  const _DuoResumeStrip({
    required this.bound,
    required this.busy,
    this.onResume,
    this.onCopyInviteCode,
  });

  @override
  Widget build(BuildContext context) {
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
            ? '${bound.partnerNickname} 在线'
            : '${bound.partnerNickname} 离线';
    final progress = bound.totalDurationMs > 0
        ? (bound.lastPosMs / bound.totalDurationMs).clamp(0.04, 0.99)
        : 0.35;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        InkWell(
          onTap: busy ? null : onResume,
          borderRadius: BorderRadius.circular(14),
          child: Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: colorScheme.surfaceContainer,
              borderRadius: BorderRadius.circular(14),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                if (bound.hasResumeMedia) ...[
                  ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: SizedBox(
                      width: 44,
                      height: 64,
                      child: bound.isComic
                          ? DecoratedBox(
                              decoration: const BoxDecoration(
                                gradient: LinearGradient(
                                  begin: Alignment.topLeft,
                                  end: Alignment.bottomRight,
                                  colors: [
                                    Color(0xFF3A2730),
                                    Color(0xFF674754),
                                  ],
                                ),
                              ),
                              child: Icon(
                                Icons.auto_stories_outlined,
                                size: 20,
                                color: Colors.white.withValues(alpha: 0.72),
                              ),
                            )
                          : VideoPosterArtwork(
                              mediaId: bound.spaceId,
                              showMonogram: true,
                            ),
                    ),
                  ),
                  const SizedBox(width: 12),
                ],
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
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
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              statusLabel,
                              style: theme.textTheme.labelMedium,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          if (bound.hasResumeMedia)
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: bound.isComic
                                    ? colorScheme.tertiaryContainer
                                    : colorScheme.primaryContainer,
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                bound.isComic ? '漫画' : '影视',
                                style: theme.textTheme.labelSmall?.copyWith(
                                  fontSize: 10,
                                  fontWeight: FontWeight.w600,
                                  color: bound.isComic
                                      ? colorScheme.onTertiaryContainer
                                      : colorScheme.onPrimaryContainer,
                                ),
                              ),
                            ),
                          if (bound.hasResumeMedia && !bound.isComic) ...[
                            const SizedBox(width: 8),
                            Text(
                              CadenceTypography.formatDuration(
                                Duration(milliseconds: bound.lastPosMs),
                              ),
                              style: CadenceTypography.tabular(
                                (theme.textTheme.labelMedium ??
                                        const TextStyle())
                                    .copyWith(color: colorScheme.tertiary),
                              ),
                            ),
                          ],
                        ],
                      ),
                      if (bound.hasResumeMedia) ...[
                        const SizedBox(height: 6),
                        Text(
                          bound.lastMediaTitle,
                          style: theme.textTheme.titleSmall,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        if (bound.lastEpisodeTitle.isNotEmpty) ...[
                          const SizedBox(height: 2),
                          Text(
                            '上次看到：${bound.lastEpisodeTitle}',
                            style: theme.textTheme.bodySmall,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                        if (!bound.isComic) ...[
                          const SizedBox(height: 8),
                          ClipRRect(
                            borderRadius: BorderRadius.circular(999),
                            child: LinearProgressIndicator(
                              value: progress,
                              minHeight: 3,
                              color: colorScheme.tertiary,
                            ),
                          ),
                        ],
                      ],
                    ],
                  ),
                ),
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
                Expanded(
                  child: Text(
                    '邀请码 ${CadenceTypography.formatRoomCode(bound.inviteCode!)}',
                    style: CadenceTypography.tabular(
                      (theme.textTheme.labelMedium ?? const TextStyle())
                          .copyWith(
                        color: colorScheme.onTertiaryContainer,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
                if (onCopyInviteCode != null)
                  TextButton.icon(
                    key: const ValueKey('home_duo_copy_code_btn'),
                    onPressed: onCopyInviteCode,
                    icon: const Icon(Icons.copy_rounded, size: 15),
                    label: const Text('复制'),
                  ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}

/// Spacious, serene Party Room card with progressive-disclosure modals.
class PartyRoomCard extends StatelessWidget {
  final bool busy;
  final String? errorText;
  final String defaultNickname;
  final String? activePartyCode;
  final String? activePartyName;
  final ValueChanged<SpaceJoinConfig> onJoinByCode;
  final ValueChanged<PartyCreateConfig> onCreateParty;
  final VoidCallback? onCopyActivePartyCode;
  final VoidCallback? onReenterParty;

  const PartyRoomCard({
    super.key,
    required this.busy,
    required this.defaultNickname,
    required this.onJoinByCode,
    required this.onCreateParty,
    this.errorText,
    this.activePartyCode,
    this.activePartyName,
    this.onCopyActivePartyCode,
    this.onReenterParty,
  });

  Future<void> _openCreateModal(BuildContext context) async {
    final config = await showCadenceFormModal<PartyCreateConfig>(
      context: context,
      builder: (_) => PartyCreateDialog(initialNickname: defaultNickname),
    );
    if (config != null) {
      onCreateParty(config);
    }
  }

  Future<void> _openJoinModal(BuildContext context) async {
    final config = await showCadenceFormModal<SpaceJoinConfig>(
      context: context,
      builder: (_) => SpaceJoinDialog(
        isDuo: false,
        initialNickname: defaultNickname,
      ),
    );
    if (config != null) {
      onJoinByCode(config);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    final isCompact = MediaQuery.sizeOf(context).width < 480;

    return Container(
      key: const ValueKey('home_party_room_card'),
      padding: EdgeInsets.all(isCompact ? 18 : 24),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(18),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              color: colorScheme.secondaryContainer,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(
              Icons.groups_outlined,
              size: 22,
              color: colorScheme.onSecondaryContainer,
            ),
          ),
          const SizedBox(height: 20),
          Text(
            '好友放映厅',
            style: theme.textTheme.titleLarge,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          const SizedBox(height: 6),
          Text(
            '多人实时同步观影与共读，自由协同或房主控场',
            style: theme.textTheme.bodyMedium?.copyWith(
              color: colorScheme.onSurfaceVariant,
            ),
          ),
          if (activePartyCode != null && activePartyCode!.isNotEmpty) ...[
            const SizedBox(height: 20),
            Container(
              key: const ValueKey('home_party_created_banner'),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: colorScheme.secondaryContainer,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          activePartyName?.isNotEmpty == true
                              ? activePartyName!
                              : '最近的放映厅',
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: colorScheme.onSecondaryContainer,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '房间码 ${CadenceTypography.formatRoomCode(activePartyCode!)}',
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
                  if (onCopyActivePartyCode != null)
                    IconButton(
                      key: const ValueKey('home_party_copy_code_btn'),
                      tooltip: '复制房间码',
                      visualDensity: VisualDensity.compact,
                      onPressed: onCopyActivePartyCode,
                      icon: Icon(
                        Icons.copy_rounded,
                        size: 17,
                        color: colorScheme.onSecondaryContainer,
                      ),
                    ),
                  if (onReenterParty != null)
                    TextButton(
                      onPressed: busy ? null : onReenterParty,
                      child: const Text('返回'),
                    ),
                ],
              ),
            ),
          ],
          if (errorText != null) ...[
            const SizedBox(height: 16),
            _InlineErrorMessage(message: errorText!),
          ],
          const SizedBox(height: 24),
          Row(
            children: [
              Expanded(
                child: FilledButton(
                  key: const ValueKey('home_party_create_btn'),
                  onPressed: busy ? null : () => _openCreateModal(context),
                  child: const Text('创建放映厅'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: OutlinedButton(
                  key: const ValueKey('home_party_join_btn'),
                  onPressed: busy ? null : () => _openJoinModal(context),
                  child: const Text('加入放映厅'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Clean progressive-disclosure dialog for creating a Private Duo space.
class DuoCreateDialog extends StatefulWidget {
  final String initialNickname;

  const DuoCreateDialog({
    super.key,
    required this.initialNickname,
  });

  @override
  State<DuoCreateDialog> createState() => _DuoCreateDialogState();
}

class _DuoCreateDialogState extends State<DuoCreateDialog> {
  late final TextEditingController _spaceNameCtrl;
  late final TextEditingController _nicknameCtrl;

  @override
  void initState() {
    super.initState();
    _spaceNameCtrl = TextEditingController(text: '我们的二人影院');
    _nicknameCtrl = TextEditingController(text: widget.initialNickname);
  }

  @override
  void dispose() {
    _spaceNameCtrl.dispose();
    _nicknameCtrl.dispose();
    super.dispose();
  }

  void _submit() {
    final spaceName = _spaceNameCtrl.text.trim();
    final nickname = _nicknameCtrl.text.trim();
    Navigator.of(context).pop(
      DuoCreateConfig(
        spaceName: spaceName.isEmpty ? '我们的二人影院' : spaceName,
        nickname: nickname.isEmpty ? widget.initialNickname : nickname,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isWide = isCadenceDialogViewport(context);
    final body = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (!isWide) ...[
          Text('创建私密双人空间', style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 16),
        ],
        TextField(
          key: const ValueKey('duo_create_name_input'),
          controller: _spaceNameCtrl,
          decoration: const InputDecoration(
            labelText: '空间名称',
            hintText: '我们的二人影院',
          ),
        ),
        const SizedBox(height: 14),
        TextField(
          key: const ValueKey('duo_create_nickname_input'),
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
                  key: const ValueKey('duo_create_submit_btn'),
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
      title: const Text('创建私密双人空间'),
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
          key: const ValueKey('duo_create_submit_btn'),
          onPressed: _submit,
          child: const Text('创建并进入'),
        ),
      ],
    );
  }
}

/// Clean progressive-disclosure dialog for entering a 6-digit invite/room code.
class SpaceJoinDialog extends StatefulWidget {
  final bool isDuo;
  final String initialNickname;

  const SpaceJoinDialog({
    super.key,
    required this.isDuo,
    required this.initialNickname,
  });

  @override
  State<SpaceJoinDialog> createState() => _SpaceJoinDialogState();
}

class _SpaceJoinDialogState extends State<SpaceJoinDialog> {
  final _codeCtrl = TextEditingController();
  late final TextEditingController _nicknameCtrl;

  String get _cleanCode =>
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
    if (_cleanCode.isEmpty) return;
    final nick = _nicknameCtrl.text.trim();
    Navigator.of(context).pop(
      SpaceJoinConfig(
        code: _cleanCode,
        nickname: nick.isEmpty ? widget.initialNickname : nick,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isWide = isCadenceDialogViewport(context);
    final title = widget.isDuo ? '输入邀请码' : '加入放映厅';
    final codeKey = widget.isDuo
        ? const ValueKey('duo_join_code_input')
        : const ValueKey('party_join_code_input');
    final submitKey = widget.isDuo
        ? const ValueKey('duo_join_submit_btn')
        : const ValueKey('party_join_submit_btn');

    final body = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (!isWide) ...[
          Text(title, style: theme.textTheme.titleLarge),
          const SizedBox(height: 16),
        ],
        TextField(
          key: codeKey,
          controller: _codeCtrl,
          autofocus: true,
          onChanged: (_) => setState(() {}),
          onSubmitted: (_) => _submit(),
          textCapitalization: TextCapitalization.characters,
          inputFormatters: [
            FilteringTextInputFormatter.allow(RegExp(r'[A-Za-z0-9 ]')),
            LengthLimitingTextInputFormatter(7),
          ],
          style: CadenceTypography.tabular(
            (theme.textTheme.titleMedium ?? const TextStyle()).copyWith(
              letterSpacing: 2.2,
            ),
          ),
          decoration: InputDecoration(
            labelText: widget.isDuo ? '6 位邀请码' : '6 位房间码',
            hintText: '482 910',
          ),
        ),
        const SizedBox(height: 14),
        TextField(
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
                  key: submitKey,
                  onPressed: _cleanCode.isEmpty ? null : _submit,
                  child: const Text('加入'),
                ),
              ),
            ],
          ),
        ],
      ],
    );

    if (!isWide) return SingleChildScrollView(child: body);

    return AlertDialog(
      title: Text(title),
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
          key: submitKey,
          onPressed: _cleanCode.isEmpty ? null : _submit,
          child: const Text('加入'),
        ),
      ],
    );
  }
}

/// Refined Party Room creation dialog with clear `SegmentedButton<String>`
/// for choosing 自由协同 (`CO_CONTROL`) or 房主控场 (`HOST_ONLY`).
class PartyCreateDialog extends StatefulWidget {
  final String initialNickname;

  const PartyCreateDialog({
    super.key,
    this.initialNickname = '',
  });

  @override
  State<PartyCreateDialog> createState() => _PartyCreateDialogState();
}

class _PartyCreateDialogState extends State<PartyCreateDialog> {
  final _nameCtrl = TextEditingController(text: '周末放映厅');
  late final TextEditingController _nicknameCtrl;
  int _maxMembers = 8;
  String _controlMode = 'HOST_ONLY';

  @override
  void initState() {
    super.initState();
    _nicknameCtrl = TextEditingController(text: widget.initialNickname);
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _nicknameCtrl.dispose();
    super.dispose();
  }

  void _submit() {
    final trimmed = _nameCtrl.text.trim();
    final nick = _nicknameCtrl.text.trim();
    Navigator.of(context).pop(
      PartyCreateConfig(
        spaceName: trimmed.isEmpty ? '好友放映厅' : trimmed,
        nickname: nick,
        maxMembers: _maxMembers,
        initialControlMode: _controlMode,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isWide = isCadenceDialogViewport(context);

    final body = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (!isWide) ...[
          Text('创建好友放映厅', style: theme.textTheme.titleLarge),
          const SizedBox(height: 16),
        ],
        TextField(
          controller: _nameCtrl,
          decoration: const InputDecoration(
            labelText: '放映厅名称',
            hintText: '输入名称',
          ),
        ),
        const SizedBox(height: 14),
        TextField(
          controller: _nicknameCtrl,
          decoration: const InputDecoration(
            labelText: '你的昵称',
            hintText: '输入显示昵称',
          ),
        ),
        const SizedBox(height: 18),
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
        const SizedBox(height: 18),
        Text('播放控制', style: theme.textTheme.labelLarge),
        const SizedBox(height: 8),
        SizedBox(
          width: double.infinity,
          child: SegmentedButton<String>(
            segments: const [
              ButtonSegment<String>(
                value: 'CO_CONTROL',
                icon: Icon(Icons.sync_alt_rounded, size: 16),
                label: Text(
                  '自由协同',
                  key: ValueKey('party_create_mode_co_control'),
                ),
              ),
              ButtonSegment<String>(
                value: 'HOST_ONLY',
                icon: Icon(Icons.shield_outlined, size: 16),
                label: Text(
                  '房主控场',
                  key: ValueKey('party_create_mode_host_only'),
                ),
              ),
            ],
            selected: {_controlMode},
            onSelectionChanged: (selection) =>
                setState(() => _controlMode = selection.first),
          ),
        ),
        const SizedBox(height: 8),
        Text(
          _controlMode == 'HOST_ONLY'
              ? '由房主统一控制进度，成员暂停将暂离并可一键追平。'
              : '所有成员均可同步暂停或调节播放进度。',
          style: theme.textTheme.bodySmall?.copyWith(
            color: colorScheme.onSurfaceVariant,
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
                  key: const ValueKey('party_create_submit_btn'),
                  onPressed: _submit,
                  child: const Text('创建放映厅'),
                ),
              ),
            ],
          ),
        ],
      ],
    );

    if (!isWide) return SingleChildScrollView(child: body);

    return AlertDialog(
      title: const Text('创建好友放映厅'),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 400),
        child: SingleChildScrollView(child: body),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          key: const ValueKey('party_create_submit_btn'),
          onPressed: _submit,
          child: const Text('创建放映厅'),
        ),
      ],
    );
  }
}

/// Clean server & default nickname configuration dialog tucked behind the
/// restrained top-right status capsule and Settings page.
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

/// Validates a Cadence sync server URL before saving or connecting.
/// Empty input is allowed (clears configuration); non-empty values must use
/// `http` or `https` with a valid non-empty host (preserving reverse-proxy
/// subpaths such as `/cadence`).
String? validateCadenceServerUrl(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return null;
  if (RegExp(r'\s').hasMatch(trimmed)) {
    return '服务器地址不能包含空格，请输入以 http:// 或 https:// 开头的有效地址';
  }
  final uri = Uri.tryParse(trimmed);
  if (uri == null ||
      !uri.hasScheme ||
      (uri.scheme != 'http' && uri.scheme != 'https') ||
      uri.host.isEmpty) {
    return '请输入以 http:// 或 https:// 开头的有效服务器地址';
  }
  return null;
}

/// Shared readiness predicate used by both Together status capsule and
/// room creation/join guards.
bool isValidConfiguredServerUrl(String raw) {
  final trimmed = raw.trim();
  return trimmed.isNotEmpty && validateCadenceServerUrl(trimmed) == null;
}

class _SyncConnectionDialogState extends State<SyncConnectionDialog> {
  late final TextEditingController _serverCtrl;
  late final TextEditingController _nicknameCtrl;
  String? _serverError;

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

  void _submit() {
    final trimmedUrl = _serverCtrl.text.trim();
    final err = validateCadenceServerUrl(trimmedUrl);
    if (err != null) {
      setState(() => _serverError = err);
      return;
    }
    Navigator.of(context).pop((
      serverUrl: trimmedUrl,
      nickname: _nicknameCtrl.text.trim(),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final isWide = isCadenceDialogViewport(context);
    final body = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (!isWide) ...[
          Text('同步服务器与昵称', style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 16),
        ],
        TextField(
          key: const ValueKey('sync_server_url_input'),
          controller: _serverCtrl,
          onChanged: (_) {
            if (_serverError != null) {
              setState(() => _serverError = null);
            }
          },
          onSubmitted: (_) => _submit(),
          decoration: InputDecoration(
            labelText: '同步服务器地址',
            hintText: 'http://127.0.0.1:8080',
            errorText: _serverError,
          ),
        ),
        const SizedBox(height: 14),
        TextField(
          key: const ValueKey('sync_nickname_input'),
          controller: _nicknameCtrl,
          onSubmitted: (_) => _submit(),
          decoration: const InputDecoration(
            labelText: '默认昵称',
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
                  key: const ValueKey('sync_settings_save_btn'),
                  onPressed: _submit,
                  child: const Text('保存'),
                ),
              ),
            ],
          ),
        ],
      ],
    );

    if (!isWide) return SingleChildScrollView(child: body);

    return AlertDialog(
      title: const Text('同步服务器与昵称'),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 400),
        child: SingleChildScrollView(child: body),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          key: const ValueKey('sync_settings_save_btn'),
          onPressed: _submit,
          child: const Text('保存'),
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
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: colorScheme.errorContainer,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            Icons.error_outline_rounded,
            size: 16,
            color: colorScheme.onErrorContainer,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              style: theme.textTheme.bodySmall?.copyWith(
                color: colorScheme.onErrorContainer,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
