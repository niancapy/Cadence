import '../../../theme/cadence_theme.dart';
import '../../../theme/material_compat.dart';

/// Persisted/session preview for a bound Private Duo space (kept for
/// lightweight compatibility with callers/tests passing an initial summary).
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

/// Shared readiness predicate used by both Rooms status capsule and
/// room creation/join guards.
bool isValidConfiguredServerUrl(String raw) {
  final trimmed = raw.trim();
  return trimmed.isNotEmpty && validateCadenceServerUrl(trimmed) == null;
}

/// Clean server & default nickname configuration dialog tucked behind the
/// restrained top-right status capsule and Settings → 房间与连接 page.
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
