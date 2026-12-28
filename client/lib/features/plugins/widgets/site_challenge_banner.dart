import '../../../core/plugin/plugin_http.dart';
import '../../../theme/cadence_theme.dart';
import '../../../theme/material_compat.dart';

/// Apple HIG restrained guidance banner/card for structured site failures
/// (`challengeRequired`, `loginRequired`, `lockedChapter`, `rateLimited`,
/// `http429`, `emptyCatalog`).
///
/// Never collapses paywalled chapters, anti-bot challenges, or login gates
/// into a generic parse error, and renders empty catalogs without harsh red
/// error chrome.
class SiteChallengeBanner extends StatelessWidget {
  final PluginFailure failure;
  final String? sourceName;
  final String? detailMessage;
  final VoidCallback? onOpenWebView;
  final VoidCallback? onOpenSettings;
  final VoidCallback? onRetry;
  final bool compact;
  final bool busy;

  const SiteChallengeBanner({
    super.key,
    required this.failure,
    this.sourceName,
    this.detailMessage,
    this.onOpenWebView,
    this.onOpenSettings,
    this.onRetry,
    this.compact = false,
    this.busy = false,
  });

  /// Returns true when [failure] should be presented with [SiteChallengeBanner]
  /// instead of a generic error box.
  static bool isStructuredBannerFailure(PluginFailure failure) =>
      switch (failure) {
        PluginFailure.challengeRequired ||
        PluginFailure.loginRequired ||
        PluginFailure.lockedChapter ||
        PluginFailure.rateLimited ||
        PluginFailure.http429 ||
        PluginFailure.emptyCatalog =>
          true,
        _ => false,
      };

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    if (size.width < 260 || size.height < 120) {
      return const SizedBox.shrink();
    }
    return _buildCard(context);
  }

  Widget _buildCard(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final tokens = context.cadence;
    final isDark = theme.brightness == Brightness.dark;

    final IconData icon;
    final Color accent;
    final Color background;
    final Color borderColor;
    final String title;
    final String message;

    switch (failure) {
      case PluginFailure.challengeRequired:
        icon = Icons.verified_user_outlined;
        accent = tokens.semanticWarning;
        background = tokens.semanticWarning.withValues(
          alpha: isDark ? 0.14 : 0.10,
        );
        borderColor = tokens.semanticWarning.withValues(
          alpha: isDark ? 0.36 : 0.28,
        );
        title = '需要站点安全验证';
        message = '站点触发安全验证，可在内置浏览器中访问或稍后重试';
      case PluginFailure.loginRequired:
        icon = Icons.lock_person_outlined;
        accent = cs.primary;
        background = cs.primaryContainer.withValues(
          alpha: isDark ? 0.45 : 0.55,
        );
        borderColor = cs.primary.withValues(
          alpha: isDark ? 0.34 : 0.24,
        );
        title = '需要登录站点账号';
        message = '该图源需要登录站点账号';
      case PluginFailure.lockedChapter:
        icon = Icons.lock_outline_rounded;
        accent = cs.onSurfaceVariant;
        background = cs.surfaceContainerLow;
        borderColor = cs.outlineVariant;
        title = '受限 / 付费章节';
        message = '该章节为站点付费/受限章节，无法跳过锁章';
      case PluginFailure.rateLimited:
      case PluginFailure.http429:
        icon = Icons.hourglass_top_rounded;
        accent = tokens.semanticWarning;
        background = tokens.semanticWarning.withValues(
          alpha: isDark ? 0.14 : 0.10,
        );
        borderColor = tokens.semanticWarning.withValues(
          alpha: isDark ? 0.36 : 0.28,
        );
        title = '站点访问限流';
        message = '请求过于频繁已被站点限流，请稍后再试';
      case PluginFailure.emptyCatalog:
        icon = Icons.inbox_outlined;
        accent = cs.onSurfaceVariant;
        background = cs.surfaceContainerLow;
        borderColor = cs.outlineVariant;
        title = '暂无内容';
        message = detailMessage != null && detailMessage!.trim().isNotEmpty
            ? detailMessage!.trim()
            : '当前列表暂无可浏览内容，可稍后刷新或切换其他分类';
      default:
        icon = Icons.info_outline_rounded;
        accent = cs.onSurfaceVariant;
        background = cs.surfaceContainerLow;
        borderColor = cs.outlineVariant;
        title = '访问受限';
        message = detailMessage != null && detailMessage!.trim().isNotEmpty
            ? detailMessage!.trim()
            : failure.message;
    }

    final actions = _buildActions(context);

    return Container(
      key: ValueKey('site_challenge_banner_${failure.name}'),
      width: double.infinity,
      constraints: const BoxConstraints(maxWidth: 520),
      padding: EdgeInsets.all(compact ? 12 : 16),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: borderColor,
          width: CadenceTokens.hairlineWidth,
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 1),
                child: Icon(icon, size: compact ? 18 : 20, color: accent),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      sourceName != null && sourceName!.trim().isNotEmpty
                          ? '$title · ${sourceName!.trim()}'
                          : title,
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w600,
                        color: cs.onSurface,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      message,
                      style: theme.textTheme.bodySmall?.copyWith(
                        fontSize: 13,
                        height: 1.4,
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (actions.isNotEmpty) ...[
            SizedBox(height: compact ? 10 : 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: actions,
            ),
          ],
        ],
      ),
    );
  }

  List<Widget> _buildActions(BuildContext context) {
    final actions = <Widget>[];
    switch (failure) {
      case PluginFailure.challengeRequired:
        if (onOpenWebView != null) {
          actions.add(
            FilledButton.tonalIcon(
              key: const ValueKey('site_challenge_open_webview_btn'),
              onPressed: busy ? null : onOpenWebView,
              icon: const Icon(Icons.open_in_browser_rounded, size: 17),
              label: const Text('在内置浏览器中打开'),
            ),
          );
        }
        if (onRetry != null) {
          actions.add(
            OutlinedButton.icon(
              key: const ValueKey('site_challenge_retry_btn'),
              onPressed: busy ? null : onRetry,
              icon: const Icon(Icons.refresh_rounded, size: 17),
              label: const Text('重试'),
            ),
          );
        }
        if (onOpenSettings != null) {
          actions.add(
            TextButton.icon(
              key: const ValueKey('site_challenge_open_settings_btn'),
              onPressed: busy ? null : onOpenSettings,
              icon: const Icon(Icons.tune_rounded, size: 16),
              label: const Text('图源设置'),
            ),
          );
        }
      case PluginFailure.loginRequired:
        if (onOpenSettings != null) {
          actions.add(
            FilledButton.tonalIcon(
              key: const ValueKey('site_challenge_open_settings_btn'),
              onPressed: busy ? null : onOpenSettings,
              icon: const Icon(Icons.tune_rounded, size: 17),
              label: const Text('前往图源设置'),
            ),
          );
        }
        if (onOpenWebView != null) {
          actions.add(
            OutlinedButton.icon(
              key: const ValueKey('site_challenge_open_webview_btn'),
              onPressed: busy ? null : onOpenWebView,
              icon: const Icon(Icons.open_in_browser_rounded, size: 17),
              label: const Text('在内置浏览器中打开'),
            ),
          );
        }
        if (onRetry != null) {
          actions.add(
            TextButton(
              key: const ValueKey('site_challenge_retry_btn'),
              onPressed: busy ? null : onRetry,
              child: const Text('重试'),
            ),
          );
        }
      case PluginFailure.lockedChapter:
        break;
      case PluginFailure.rateLimited:
      case PluginFailure.http429:
        if (onRetry != null) {
          actions.add(
            OutlinedButton.icon(
              key: const ValueKey('site_challenge_retry_btn'),
              onPressed: busy ? null : onRetry,
              icon: const Icon(Icons.refresh_rounded, size: 17),
              label: const Text('重试'),
            ),
          );
        }
      case PluginFailure.emptyCatalog:
        if (onRetry != null) {
          actions.add(
            OutlinedButton.icon(
              key: const ValueKey('site_challenge_retry_btn'),
              onPressed: busy ? null : onRetry,
              icon: const Icon(Icons.refresh_rounded, size: 17),
              label: const Text('刷新'),
            ),
          );
        }
      default:
        if (onRetry != null) {
          actions.add(
            OutlinedButton.icon(
              key: const ValueKey('site_challenge_retry_btn'),
              onPressed: busy ? null : onRetry,
              icon: const Icon(Icons.refresh_rounded, size: 17),
              label: const Text('重试'),
            ),
          );
        }
    }
    return actions;
  }
}
