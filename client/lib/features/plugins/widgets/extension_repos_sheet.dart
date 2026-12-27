import 'dart:async';

import 'package:flutter/services.dart';

import '../../../core/plugin/default_extension_repos.dart';
import '../../../core/plugin/plugin_models.dart';
import '../../../theme/apple_hig_widgets.dart';
import '../../../theme/cadence_theme.dart';
import '../../../theme/material_compat.dart';
import '../../home/widgets/space_cards.dart' show isCadenceDialogViewport;
import '../plugin_hub_controller.dart';
import 'extension_store_widgets.dart';
import 'plugin_network_image.dart';

/// Opens the independent Extension Repositories Manager as a centered Material 3
/// dialog on desktop/tablet or a safe scrollable bottom sheet on mobile/landscape.
Future<void> showExtensionReposSheet(
  BuildContext context, {
  required PluginHubController pluginHub,
  void Function({required String message, required bool isError})? onFeedback,
}) {
  if (isCadenceDialogViewport(context)) {
    return showDialog<void>(
      context: context,
      builder: (dialogCtx) => Dialog(
        insetPadding: const EdgeInsets.all(24),
        clipBehavior: Clip.antiAlias,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560, maxHeight: 680),
          child: ExtensionReposPanel(
            pluginHub: pluginHub,
            isDialog: true,
            onClose: () => Navigator.of(dialogCtx).pop(),
            onFeedback: onFeedback,
          ),
        ),
      ),
    );
  }

  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (sheetCtx) {
      final size = MediaQuery.sizeOf(sheetCtx);
      final extraBottom = cadenceExtraBottomClearance(sheetCtx);
      return SizedBox(
        height: size.height * 0.88,
        child: SafeArea(
          top: false,
          child: Padding(
            padding: EdgeInsets.only(bottom: extraBottom),
            child: ExtensionReposPanel(
              pluginHub: pluginHub,
              isDialog: false,
              onClose: () => Navigator.of(sheetCtx).pop(),
              onFeedback: onFeedback,
            ),
          ),
        ),
      );
    },
  );
}

/// Independent Extension Repositories management panel:
/// - Displays real `RepoMetadata.displayName`, host, visible extension count
///   (strictly excluding hidden NSFW entries), installed count, and sync status
/// - Supports adding HTTPS repositories (with duplicate/format checks & 0 script
///   downloads for Spec v2), single-repo refresh, refresh all, copy URL, and
///   secondary-confirmed deletion with clear impact & revocation notice
class ExtensionReposPanel extends StatefulWidget {
  final PluginHubController pluginHub;
  final bool isDialog;
  final VoidCallback? onClose;
  final void Function({required String message, required bool isError})?
      onFeedback;

  const ExtensionReposPanel({
    super.key,
    required this.pluginHub,
    this.isDialog = false,
    this.onClose,
    this.onFeedback,
  });

  @override
  State<ExtensionReposPanel> createState() => _ExtensionReposPanelState();
}

class _ExtensionReposPanelState extends State<ExtensionReposPanel> {
  final TextEditingController _urlCtrl = TextEditingController();
  bool _subscribing = false;
  bool _refreshingAll = false;
  bool _restoringOfficial = false;
  final Set<String> _deletingUrls = <String>{};
  String? _bannerMessage;
  bool _bannerIsError = false;

  @override
  void initState() {
    super.initState();
    widget.pluginHub.addListener(_onHubChanged);
  }

  @override
  void didUpdateWidget(covariant ExtensionReposPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.pluginHub != widget.pluginHub) {
      oldWidget.pluginHub.removeListener(_onHubChanged);
      widget.pluginHub.addListener(_onHubChanged);
    }
  }

  @override
  void dispose() {
    widget.pluginHub.removeListener(_onHubChanged);
    _urlCtrl.dispose();
    super.dispose();
  }

  void _onHubChanged() {
    if (mounted) setState(() {});
  }

  void _report(String message, {bool isError = false}) {
    if (mounted) {
      setState(() {
        _bannerMessage = message;
        _bannerIsError = isError;
      });
    }
    widget.onFeedback?.call(message: message, isError: isError);
  }

  Future<void> _addRepository() async {
    final raw = _urlCtrl.text.trim();
    if (raw.isEmpty) {
      _report('请输入 HTTPS 扩展仓库 index.json 地址', isError: true);
      return;
    }

    // Check duplicate before sending network request.
    try {
      final parsed = pluginHttpUri(raw, trim: true);
      if (parsed.scheme == 'https' &&
          !parsed.hasFragment &&
          widget.pluginHub.repositories
              .any((r) => r.repoUrl == parsed.toString())) {
        _report('该仓库已存在，可直接点击刷新', isError: true);
        return;
      }
    } on FormatException {
      // Delegate full validation message to PluginHubController.subscribeRepository.
    }

    setState(() {
      _subscribing = true;
      _bannerMessage = null;
    });
    try {
      final manifests = await widget.pluginHub.subscribeRepository(raw);
      if (!mounted) return;
      _urlCtrl.clear();
      final visibleCount = manifests.where(widget.pluginHub.isVisible).length;
      final isV2 = manifests.any((m) => m.schemaVersion == 2);
      _report(
        isV2
            ? '已添加仓库，索引到 $visibleCount 个可见扩展（按需安装）'
            : '已添加仓库，索引到 $visibleCount 个可见扩展',
      );
    } on PluginHubException catch (e) {
      if (mounted) _report(e.message, isError: true);
    } catch (e) {
      if (mounted) {
        _report(PluginHubController.formatPluginError(e), isError: true);
      }
    } finally {
      if (mounted) setState(() => _subscribing = false);
    }
  }

  Future<void> _refreshSingle(String repoUrl) async {
    if (widget.pluginHub.isSubscribing(repoUrl)) return;
    try {
      final manifests = await widget.pluginHub.subscribeRepository(repoUrl);
      if (!mounted) return;
      final visibleCount = manifests.where(widget.pluginHub.isVisible).length;
      final displayName = widget.pluginHub.metadataForRepo(repoUrl).displayName;
      _report('已刷新「$displayName」（$visibleCount 个可见扩展）');
    } on PluginHubException catch (e) {
      if (mounted) _report(e.message, isError: true);
    } catch (e) {
      if (mounted) {
        _report(PluginHubController.formatPluginError(e), isError: true);
      }
    }
  }

  Future<void> _refreshAll() async {
    if (_refreshingAll || widget.pluginHub.repositories.isEmpty) return;
    setState(() {
      _refreshingAll = true;
      _bannerMessage = null;
    });
    try {
      final result = await widget.pluginHub.refreshAllRepositories();
      if (!mounted) return;
      if (result.failedRepos.isEmpty) {
        _report('已刷新全部 ${result.succeeded} 个仓库');
      } else if (result.succeeded > 0) {
        _report(
          '已刷新 ${result.succeeded} 个仓库，${result.failedRepos.length} 个失败',
          isError: true,
        );
      } else {
        _report('${result.failedRepos.length} 个仓库刷新失败，请稍后重试', isError: true);
      }
    } on PluginHubException catch (e) {
      if (mounted) _report(e.message, isError: true);
    } catch (e) {
      if (mounted) {
        _report(PluginHubController.formatPluginError(e), isError: true);
      }
    } finally {
      if (mounted) setState(() => _refreshingAll = false);
    }
  }

  Future<void> _copyUrl(String repoUrl) async {
    await Clipboard.setData(ClipboardData(text: repoUrl));
    if (mounted) {
      _report('已复制仓库地址');
    }
  }

  Future<void> _retryOfficialSeeding() async {
    if (widget.pluginHub.defaultRepoSeedState.isSeeding ||
        widget.pluginHub.hasCorruptedReposStorage) {
      return;
    }
    final report = await widget.pluginHub.retryDefaultRepoSeeding();
    if (!mounted) return;
    if (!report.hasFailures && widget.pluginHub.isOfficialRepoSubscribed) {
      final meta = widget.pluginHub
          .metadataForRepo(DefaultExtensionRepos.fullCatalogUrl);
      _report('已加载「${meta.displayName}」（${meta.pluginCount} 个可见扩展）');
    }
  }

  Future<void> _restoreOfficialRepo() async {
    if (_restoringOfficial ||
        widget.pluginHub.defaultRepoSeedState.isSeeding ||
        widget.pluginHub.hasCorruptedReposStorage) {
      return;
    }
    setState(() {
      _restoringOfficial = true;
      _bannerMessage = null;
    });
    try {
      final manifests = await widget.pluginHub.restoreOfficialRepository();
      if (!mounted) return;
      final visibleCount = manifests.where(widget.pluginHub.isVisible).length;
      _report('已恢复官方扩展仓，索引到 $visibleCount 个可见扩展（按需安装）');
    } on PluginHubException catch (e) {
      if (mounted) _report(e.message, isError: true);
    } catch (e) {
      if (mounted) {
        _report(PluginHubController.formatPluginError(e), isError: true);
      }
    } finally {
      if (mounted) setState(() => _restoringOfficial = false);
    }
  }

  int _visibleInstalledCountForRepo(String repoUrl) {
    return widget.pluginHub.installedPlugins
        .where((p) => p.repoUrl == repoUrl && widget.pluginHub.isVisible(p))
        .length;
  }

  Future<void> _confirmDeleteRepository(SubscribedRepoRecord repo) async {
    final displayName = widget.pluginHub.metadataForRepo(repo.repoUrl).displayName;
    final installedCount = _visibleInstalledCountForRepo(repo.repoUrl);
    final cs = Theme.of(context).colorScheme;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        title: const Text('删除扩展仓库'),
        content: Text(
          installedCount > 0
              ? '确认删除「$displayName」？该仓库下有 $installedCount 个已安装扩展，删除后将立即撤销这些扩展的授权、清除本地脚本缓存与相关搜索命中，并移出置顶与最近使用。'
              : '确认删除「$displayName」？删除后将移除该仓库索引并撤销相关订阅授权。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogCtx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            key: const ValueKey('extension_repo_delete_confirm_btn'),
            style: FilledButton.styleFrom(
              backgroundColor: cs.error,
              foregroundColor: cs.onError,
            ),
            onPressed: () => Navigator.of(dialogCtx).pop(true),
            child: const Text('确认删除'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _deletingUrls.add(repo.repoUrl));
    try {
      await widget.pluginHub.removeRepository(repo.repoUrl);
      if (mounted) {
        _report('已删除仓库「$displayName」并撤销相关扩展授权');
      }
    } on PluginHubException catch (e) {
      if (mounted) _report(e.message, isError: true);
    } catch (e) {
      if (mounted) {
        _report(PluginHubController.formatPluginError(e), isError: true);
      }
    } finally {
      if (mounted) {
        setState(() => _deletingUrls.remove(repo.repoUrl));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < 260 || constraints.maxHeight < 120) {
          return const SizedBox.shrink();
        }
        return _buildContent(context, constraints);
      },
    );
  }

  Widget _buildContent(BuildContext context, BoxConstraints constraints) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final hub = widget.pluginHub;
    final repos = hub.repositories;
    final allRepoUrls = [for (final r in repos) r.repoUrl];
    final narrow = constraints.maxWidth < 400;

    return Material(
      key: const ValueKey('extension_repos_sheet'),
      color: cs.surface,
      child: Column(
        children: [
          AppleSheetHeader(
            title: '扩展仓库',
            showGrabber: !widget.isDialog,
            badge: repos.isNotEmpty
                ? Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: cs.surfaceContainer,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      '${repos.length}',
                      style: CadenceTypography.tabular(
                        theme.textTheme.labelSmall ?? const TextStyle(),
                      ),
                    ),
                  )
                : null,
            trailing: TextButton.icon(
              key: const ValueKey('extension_repos_refresh_all_btn'),
              onPressed: (repos.isEmpty ||
                      _refreshingAll ||
                      hub.hasCorruptedReposStorage)
                  ? null
                  : () => unawaited(_refreshAll()),
              style: TextButton.styleFrom(
                minimumSize: const Size(44, 36),
                padding: const EdgeInsets.symmetric(horizontal: 10),
                visualDensity: VisualDensity.compact,
              ),
              icon: _refreshingAll
                  ? const SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.sync_rounded, size: 17),
              label: Text(narrow ? '刷新' : '全部刷新'),
            ),
            onClose: widget.onClose,
          ),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 20),
              children: [
                AppleGroupedSection(
                  header: '添加仓库',
                  footer: '支持 Cadence Spec v1/v2 与小果 (guoapp) HTTPS 索引，按需安装零自动脚本下载',
                  children: [
                    Padding(
                      padding: const EdgeInsets.all(14),
                      child: narrow
                          ? Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                TextField(
                                  key: const ValueKey('plugin_repo_url_input'),
                                  controller: _urlCtrl,
                                  enabled: !hub.hasCorruptedReposStorage &&
                                      !_subscribing,
                                  onSubmitted: (_) =>
                                      _subscribing ? null : _addRepository(),
                                  decoration: const InputDecoration(
                                    hintText:
                                        'https://example.com/index.v2.json',
                                  ),
                                ),
                                const SizedBox(height: 10),
                                FilledButton(
                                  key: const ValueKey(
                                      'plugin_repo_subscribe_btn'),
                                  onPressed: (hub.hasCorruptedReposStorage ||
                                          _subscribing)
                                      ? null
                                      : () => unawaited(_addRepository()),
                                  child: _subscribing
                                      ? const SizedBox(
                                          width: 16,
                                          height: 16,
                                          child: CircularProgressIndicator(
                                            strokeWidth: 2,
                                          ),
                                        )
                                      : const Text('添加仓库'),
                                ),
                              ],
                            )
                          : Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Expanded(
                                  child: TextField(
                                    key:
                                        const ValueKey('plugin_repo_url_input'),
                                    controller: _urlCtrl,
                                    enabled: !hub.hasCorruptedReposStorage &&
                                        !_subscribing,
                                    onSubmitted: (_) =>
                                        _subscribing ? null : _addRepository(),
                                    decoration: const InputDecoration(
                                      hintText:
                                          'https://example.com/index.v2.json',
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 10),
                                FilledButton(
                                  key: const ValueKey(
                                      'plugin_repo_subscribe_btn'),
                                  onPressed: (hub.hasCorruptedReposStorage ||
                                          _subscribing)
                                      ? null
                                      : () => unawaited(_addRepository()),
                                  child: _subscribing
                                      ? const SizedBox(
                                          width: 16,
                                          height: 16,
                                          child: CircularProgressIndicator(
                                            strokeWidth: 2,
                                          ),
                                        )
                                      : const Text('添加仓库'),
                                ),
                              ],
                            ),
                    ),
                  ],
                ),
                if (hub.defaultRepoSeedState.isSeeding) ...[
                  const SizedBox(height: 12),
                  Container(
                    key: const ValueKey('extension_repos_seed_loading_banner'),
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                    decoration: BoxDecoration(
                      color: cs.primaryContainer.withValues(alpha: 0.55),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Row(
                      children: [
                        SizedBox(
                          width: 15,
                          height: 15,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: cs.primary,
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            '正在加载官方扩展仓目录…',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: cs.onPrimaryContainer,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ] else if (hub.defaultRepoSeedState.isFailed) ...[
                  const SizedBox(height: 12),
                  Container(
                    key: const ValueKey('extension_repos_seed_failed_banner'),
                    width: double.infinity,
                    padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
                    decoration: BoxDecoration(
                      color: cs.secondaryContainer.withValues(alpha: 0.72),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          Icons.cloud_off_rounded,
                          size: 18,
                          color: cs.onSecondaryContainer,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            hub.defaultRepoSeedState.errorMessage ??
                                '官方扩展仓暂时无法连接，请检查网络后点击重试',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: cs.onSecondaryContainer,
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        TextButton(
                          key: const ValueKey('extension_repos_seed_retry_btn'),
                          onPressed: hub.hasCorruptedReposStorage
                              ? null
                              : () => unawaited(_retryOfficialSeeding()),
                          style: TextButton.styleFrom(
                            minimumSize: const Size(0, 34),
                            padding: const EdgeInsets.symmetric(horizontal: 10),
                            visualDensity: VisualDensity.compact,
                          ),
                          child: const Text('立即重试'),
                        ),
                      ],
                    ),
                  ),
                ],
                if (!hub.isOfficialRepoSubscribed &&
                    !hub.hasCorruptedReposStorage) ...[
                  const SizedBox(height: 14),
                  AppleGroupedSection(
                    header: '官方扩展仓',
                    children: [
                      Padding(
                        key: const ValueKey(
                          'extension_repos_restore_official_card',
                        ),
                        padding: const EdgeInsets.all(14),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Text(
                              'Cadence 官方扩展仓',
                              style: theme.textTheme.titleSmall,
                            ),
                            const SizedBox(height: 4),
                            Text(
                              '包含全部官方漫画与影视扩展目录，按需一键安装，零自动脚本下载',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: cs.onSurfaceVariant,
                              ),
                            ),
                            const SizedBox(height: 10),
                            FilledButton.tonalIcon(
                              key: const ValueKey(
                                'extension_repos_restore_official_btn',
                              ),
                              onPressed: (_restoringOfficial ||
                                      hub.defaultRepoSeedState.isSeeding)
                                  ? null
                                  : () => unawaited(_restoreOfficialRepo()),
                              icon: (_restoringOfficial ||
                                      hub.defaultRepoSeedState.isSeeding)
                                  ? const SizedBox(
                                      width: 15,
                                      height: 15,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    )
                                  : const Icon(
                                      Icons.restore_rounded,
                                      size: 17,
                                    ),
                              label: const Text('一键恢复官方扩展仓'),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ],
                if (_bannerMessage != null) ...[
                  const SizedBox(height: 12),
                  Container(
                    key: ValueKey(
                      _bannerIsError
                          ? 'plugin_repo_error_banner'
                          : 'plugin_repo_success_banner',
                    ),
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                    decoration: BoxDecoration(
                      color: _bannerIsError
                          ? cs.errorContainer
                          : cs.primaryContainer,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            _bannerMessage!,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: _bannerIsError
                                  ? cs.onErrorContainer
                                  : cs.onPrimaryContainer,
                            ),
                          ),
                        ),
                        IconButton(
                          tooltip: '关闭提示',
                          constraints: const BoxConstraints(
                            minWidth: 32,
                            minHeight: 32,
                          ),
                          padding: EdgeInsets.zero,
                          onPressed: () =>
                              setState(() => _bannerMessage = null),
                          icon: Icon(
                            Icons.close_rounded,
                            size: 16,
                            color: _bannerIsError
                                ? cs.onErrorContainer
                                : cs.onPrimaryContainer,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 18),
                if (repos.isEmpty)
                  const AppleEmptyState(
                    icon: Icons.bookmarks_outlined,
                    title: '尚未订阅任何扩展仓库',
                    description:
                        '仅支持 HTTPS 仓库地址；订阅 Spec v2 或小果影视源仓库时不会自动下载任何扩展脚本',
                  )
                else
                  AppleGroupedSection(
                    header: '已订阅仓库',
                    dividerIndent: 16,
                    children: [
                      for (final repo in repos)
                        _RepoMetadataCard(
                          repo: repo,
                          metadata: hub.metadataForRepo(repo.repoUrl),
                          subtitle: DefaultExtensionRepos.formatRepoSubtitle(
                            repo.repoUrl,
                            allRepoUrls,
                          ),
                          installedCount:
                              _visibleInstalledCountForRepo(repo.repoUrl),
                          isSyncing: hub.isSubscribing(repo.repoUrl),
                          isDeleting: _deletingUrls.contains(repo.repoUrl),
                          onCopy: () => unawaited(_copyUrl(repo.repoUrl)),
                          onRefresh: () =>
                              unawaited(_refreshSingle(repo.repoUrl)),
                          onDelete: () =>
                              unawaited(_confirmDeleteRepository(repo)),
                        ),
                    ],
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _RepoMetadataCard extends StatelessWidget {
  final SubscribedRepoRecord repo;
  final RepoMetadata metadata;
  final String subtitle;
  final int installedCount;
  final bool isSyncing;
  final bool isDeleting;
  final VoidCallback onCopy;
  final VoidCallback onRefresh;
  final VoidCallback onDelete;

  const _RepoMetadataCard({
    required this.repo,
    required this.metadata,
    required this.subtitle,
    required this.installedCount,
    required this.isSyncing,
    required this.isDeleting,
    required this.onCopy,
    required this.onRefresh,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final busy = isSyncing || isDeleting;

    final fallbackIcon = Container(
      width: 38,
      height: 38,
      decoration: BoxDecoration(
        color: cs.primaryContainer,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Icon(
        Icons.bookmarks_outlined,
        size: 20,
        color: cs.primary,
      ),
    );

    final iconUrl = metadata.iconUrl.trim();
    final avatar = (iconUrl.isNotEmpty && iconUrl.startsWith('https://'))
        ? ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: SizedBox(
              width: 38,
              height: 38,
              child: Image(
                image: PluginNetworkImage(iconUrl, const {}),
                fit: BoxFit.cover,
                errorBuilder: (_, __, ___) => fallbackIcon,
                loadingBuilder: (_, child, progress) =>
                    progress == null ? child : fallbackIcon,
              ),
            ),
          )
        : fallbackIcon;

    return Padding(
      key: ValueKey('plugin_repo_card_${repo.repoUrl}'),
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              avatar,
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            metadata.displayName,
                            key: ValueKey('extension_repo_title_${repo.repoUrl}'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.titleSmall,
                          ),
                        ),
                        const SizedBox(width: 6),
                        if (metadata.isGuoapp)
                          ExtensionMicroBadge(
                            key: ValueKey(
                              'extension_repo_badge_guoapp_${repo.repoUrl}',
                            ),
                            label: '小果源',
                            background: cs.tertiaryContainer,
                            foreground: cs.onTertiaryContainer,
                          )
                        else
                          ExtensionMicroBadge(
                            label: metadata.schemaVersion == 2
                                ? 'Spec v2'
                                : 'v1',
                            background: cs.surfaceContainerHigh,
                            foreground: cs.onSurfaceVariant,
                          ),
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text(
                      subtitle,
                      key: ValueKey('extension_repo_subtitle_${repo.repoUrl}'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              ExtensionSyncStatusCapsule(
                syncing: isSyncing,
                errorMessage: metadata.lastSyncError,
              ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 10,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                '共 ${metadata.pluginCount} 个扩展 · 已装 $installedCount 个',
                style: CadenceTypography.tabular(
                  theme.textTheme.bodySmall ?? const TextStyle(),
                ),
              ),
              Text(
                formatRelativeSyncTime(metadata.lastRefreshedAtMs),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: cs.onSurfaceVariant,
                ),
              ),
            ],
          ),
          if (metadata.lastSyncError != null &&
              metadata.lastSyncError!.isNotEmpty) ...[
            const SizedBox(height: 8),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
              decoration: BoxDecoration(
                color: cs.errorContainer.withValues(alpha: 0.72),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                metadata.lastSyncError!,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: cs.onErrorContainer,
                  fontSize: 11.5,
                ),
              ),
            ),
          ],
          const SizedBox(height: 10),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              TextButton.icon(
                key: ValueKey('extension_repo_copy_${repo.repoUrl}'),
                onPressed: onCopy,
                style: TextButton.styleFrom(
                  minimumSize: const Size(0, 36),
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  visualDensity: VisualDensity.compact,
                ),
                icon: const Icon(Icons.copy_rounded, size: 15),
                label: const Text('复制地址'),
              ),
              TextButton.icon(
                key: ValueKey('extension_repo_refresh_${repo.repoUrl}'),
                onPressed: busy ? null : onRefresh,
                style: TextButton.styleFrom(
                  minimumSize: const Size(0, 36),
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  visualDensity: VisualDensity.compact,
                ),
                icon: const Icon(Icons.refresh_rounded, size: 16),
                label: const Text('刷新'),
              ),
              TextButton.icon(
                key: ValueKey('extension_repo_delete_${repo.repoUrl}'),
                onPressed: busy ? null : onDelete,
                style: TextButton.styleFrom(
                  minimumSize: const Size(0, 36),
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  visualDensity: VisualDensity.compact,
                  foregroundColor: cs.error,
                ),
                icon: const Icon(Icons.delete_outline_rounded, size: 16),
                label: const Text('删除'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
