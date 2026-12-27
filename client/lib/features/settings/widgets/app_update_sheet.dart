import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/services.dart';

import '../../../core/config/app_config.dart';
import '../../../core/platform/external_url_launcher.dart';
import '../../../core/update/app_update_service.dart';
import '../../../theme/apple_hig_widgets.dart';
import '../../../theme/material_compat.dart';
import '../../home/widgets/space_cards.dart' show isCadenceDialogViewport;

class AppUpdateSheet extends StatefulWidget {
  final AppUpdateCheckResult result;
  final ExternalUrlLauncher launcher;

  const AppUpdateSheet(
      {super.key, required this.result, required this.launcher});

  @override
  State<AppUpdateSheet> createState() => _AppUpdateSheetState();
}

class _AppUpdateSheetState extends State<AppUpdateSheet> {
  String? _feedback;

  Future<void> _open(String url) async {
    final opened = await widget.launcher.openHttpsUrl(url);
    if (!opened && mounted) await _copy(url, fallback: true);
  }

  Future<void> _copy(String url, {bool fallback = false}) async {
    String message;
    try {
      await Clipboard.setData(ClipboardData(text: url));
      message = fallback ? '无法打开浏览器，已复制链接' : '链接已复制';
    } on PlatformException {
      message = '复制失败，请手动复制下方链接\n$url';
    }
    if (mounted) setState(() => _feedback = message);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final desktop = isCadenceDialogViewport(context);
    final release = widget.result.release;
    final asset = release == null
        ? null
        : AppUpdateService.matchAssetForPlatform(
            release.assets, defaultTargetPlatform);
    final page = release?.htmlUrl ?? AppConfig.githubReleasesPageUrl;
    final details = SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          AppleSheetHeader(
            title: release == null ? '检查更新失败' : '发现新版本',
            showGrabber: !desktop,
            onClose: () => Navigator.of(context).pop(),
          ),
          if (release == null) ...[
            Text(widget.result.errorMessage!),
            const SizedBox(height: 20),
            FilledButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('重试'),
            ),
          ] else ...[
            Center(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: theme.colorScheme.primaryContainer,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                  child: Text(
                    '${AppConfig.displayVersion} → ${release.tagName}',
                    style: theme.textTheme.titleSmall?.copyWith(
                      color: theme.colorScheme.onPrimaryContainer,
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 20),
            Text('更新说明', style: theme.textTheme.titleSmall),
            const SizedBox(height: 6),
            Text(release.body.isEmpty ? '暂无更新说明' : release.body),
            const SizedBox(height: 20),
            if (asset != null) ...[
              Text(
                '${asset.name} · ${(asset.size / 1048576).toStringAsFixed(1)} MB',
                style: theme.textTheme.bodySmall,
              ),
              const SizedBox(height: 8),
            ],
            FilledButton(
              onPressed: () => _open(asset?.downloadUrl ?? page),
              child: Text(asset == null ? '前往发布页下载' : '前往下载安装包'),
            ),
          ],
          if (asset != null || release == null)
            TextButton(
              onPressed: () => _open(page),
              child: Text(release == null ? '打开发布页' : '查看发布页'),
            ),
          if (release != null)
            TextButton(
              onPressed: () => _copy(asset?.downloadUrl ?? page),
              child: Text(asset == null ? '复制发布页链接' : '复制下载链接'),
            ),
        ],
      ),
    );
    final content = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(child: details),
        if (_feedback != null)
          Semantics(
            liveRegion: true,
            child: SelectableText(_feedback!, textAlign: TextAlign.center),
          ),
      ],
    );
    if (!desktop) return content;
    return Dialog(
      child: SizedBox(
        width: 440,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 6, 20, 16),
          child: content,
        ),
      ),
    );
  }
}
