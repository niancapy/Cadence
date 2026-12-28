import 'dart:async';

import 'package:flutter/services.dart';

import '../../../core/plugin/guoapp_models.dart';
import '../../../core/plugin/plugin_models.dart';
import '../../../core/plugin/source_preferences.dart';
import '../../../theme/apple_hig_widgets.dart';
import '../../../theme/cadence_theme.dart';
import '../../../theme/material_compat.dart';
import '../plugin_hub_controller.dart';
import 'extension_meta_badges.dart';
import 'extension_store_widgets.dart';
import 'source_settings_sheet.dart';

/// Mihon-inspired Extension Details view usable both as a desktop Master-Detail
/// right side pane (`isSidePane: true`) and inside [ExtensionDetailsPage] on
/// mobile/tablet (`isSidePane: false`).
///
/// Strictly enforces [PluginHubController.isVisible]: when `showNsfw` is turned
/// off, any adult extension metadata, identifiers, SHA-256 hashes, and action
/// buttons are immediately scrubbed and replaced by a safe hidden notice.
class ExtensionDetailsPanel extends StatelessWidget {
  final PluginManifest plugin;
  final PluginHubController pluginHub;
  final bool isSidePane;
  final VoidCallback? onClose;
  final ValueChanged<PluginManifest>? onBrowsePopular;
  final ValueChanged<PluginManifest>? onBrowseLatest;
  final ValueChanged<PluginManifest>? onBrowseSearch;
  final void Function({required String message, required bool isError})?
      onStatusFeedback;

  const ExtensionDetailsPanel({
    super.key,
    required this.plugin,
    required this.pluginHub,
    required this.isSidePane,
    this.onClose,
    this.onBrowsePopular,
    this.onBrowseLatest,
    this.onBrowseSearch,
    this.onStatusFeedback,
  });

  @override
  Widget build(BuildContext context) {
    return _ExtensionDetailsBody(
      plugin: plugin,
      pluginHub: pluginHub,
      isSidePane: isSidePane,
      onClose: onClose,
      onBrowsePopular: onBrowsePopular,
      onBrowseLatest: onBrowseLatest,
      onBrowseSearch: onBrowseSearch,
      onStatusFeedback: onStatusFeedback,
    );
  }
}

/// Full-screen pushed route wrapper around [ExtensionDetailsPanel] for mobile
/// and tablet viewports, including `< 260×120` warm-up protection and Android
/// 48dp navigation bar clearance.
class ExtensionDetailsPage extends StatefulWidget {
  final PluginManifest plugin;
  final PluginHubController pluginHub;
  final ValueChanged<PluginManifest>? onBrowsePopular;
  final ValueChanged<PluginManifest>? onBrowseLatest;
  final ValueChanged<PluginManifest>? onBrowseSearch;
  final void Function({required String message, required bool isError})?
      onStatusFeedback;

  const ExtensionDetailsPage({
    super.key,
    required this.plugin,
    required this.pluginHub,
    this.onBrowsePopular,
    this.onBrowseLatest,
    this.onBrowseSearch,
    this.onStatusFeedback,
  });

  @override
  State<ExtensionDetailsPage> createState() => _ExtensionDetailsPageState();
}

class _ExtensionDetailsPageState extends State<ExtensionDetailsPage> {
  ModalRoute<dynamic>? _ownRoute;
  bool _revocationPopScheduled = false;

  @override
  void initState() {
    super.initState();
    widget.pluginHub.addListener(_onHubChanged);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _ownRoute = ModalRoute.of(context);
  }

  @override
  void didUpdateWidget(covariant ExtensionDetailsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.pluginHub != widget.pluginHub) {
      oldWidget.pluginHub.removeListener(_onHubChanged);
      widget.pluginHub.addListener(_onHubChanged);
    }
  }

  @override
  void dispose() {
    widget.pluginHub.removeListener(_onHubChanged);
    super.dispose();
  }

  void _onHubChanged() {
    if (!mounted) return;
    final resolved = _resolveManifest(widget.pluginHub, widget.plugin);
    final visible = resolved != null && widget.pluginHub.isVisible(resolved);
    if (!visible) {
      if (!_revocationPopScheduled) {
        _revocationPopScheduled = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          final route = _ownRoute;
          if (route != null && route.isActive && !route.isFirst) {
            Navigator.of(context).removeRoute(route);
          }
        });
      }
    } else {
      _revocationPopScheduled = false;
    }
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < 260 || constraints.maxHeight < 120) {
          return const SizedBox.shrink();
        }
        final resolved = _resolveManifest(widget.pluginHub, widget.plugin);
        final visible =
            resolved != null && widget.pluginHub.isVisible(resolved);
        return Scaffold(
          key: const ValueKey('extension_details_page'),
          appBar: AppBar(
            leading: IconButton(
              key: const ValueKey('extension_details_back_btn'),
              tooltip: '返回',
              onPressed: () => Navigator.of(context).maybePop(),
              icon: const Icon(Icons.arrow_back_rounded),
            ),
            title: Text(
              visible ? resolved.name : '扩展详情',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            bottom: const PreferredSize(
              preferredSize: Size.fromHeight(CadenceTokens.hairlineWidth),
              child: AppleHairlineDivider(),
            ),
          ),
          body: SafeArea(
            top: false,
            child: ExtensionDetailsPanel(
              plugin: resolved ?? widget.plugin,
              pluginHub: widget.pluginHub,
              isSidePane: false,
              onClose: () => Navigator.of(context).maybePop(),
              onBrowsePopular: widget.onBrowsePopular,
              onBrowseLatest: widget.onBrowseLatest,
              onBrowseSearch: widget.onBrowseSearch,
              onStatusFeedback: widget.onStatusFeedback,
            ),
          ),
        );
      },
    );
  }
}

PluginManifest? _resolveManifest(
  PluginHubController hub,
  PluginManifest target,
) {
  final installed = hub.installedManifestFor(target);
  if (installed != null) return installed;
  for (final candidate in hub.allPlugins) {
    if (candidate.repoUrl == target.repoUrl && candidate.id == target.id) {
      return candidate;
    }
  }
  return null;
}

class _ExtensionDetailsBody extends StatefulWidget {
  final PluginManifest plugin;
  final PluginHubController pluginHub;
  final bool isSidePane;
  final VoidCallback? onClose;
  final ValueChanged<PluginManifest>? onBrowsePopular;
  final ValueChanged<PluginManifest>? onBrowseLatest;
  final ValueChanged<PluginManifest>? onBrowseSearch;
  final void Function({required String message, required bool isError})?
      onStatusFeedback;

  const _ExtensionDetailsBody({
    required this.plugin,
    required this.pluginHub,
    required this.isSidePane,
    this.onClose,
    this.onBrowsePopular,
    this.onBrowseLatest,
    this.onBrowseSearch,
    this.onStatusFeedback,
  });

  @override
  State<_ExtensionDetailsBody> createState() => _ExtensionDetailsBodyState();
}

class _ExtensionDetailsBodyState extends State<_ExtensionDetailsBody> {
  bool _clearingCache = false;
  bool _togglingEnabled = false;
  GuoappManifest? _guoappManifest;
  String? _guoappManifestLookupKey;
  int _guoappLoadSeq = 0;

  void _syncGuoappManifestLoad(PluginManifest? active, bool isInstalled) {
    final hub = widget.pluginHub;
    if (active == null ||
        !hub.isVisible(active) ||
        !active.isGuoapp ||
        !isInstalled) {
      if (_guoappManifest != null || _guoappManifestLookupKey != null) {
        _guoappLoadSeq++;
        _guoappManifest = null;
        _guoappManifestLookupKey = null;
      }
      return;
    }
    final lookupKey =
        '${active.repoUrl}::${active.id}::${active.version}::${hub.catalogRevision}::${hub.visibilityRevision}';
    if (_guoappManifestLookupKey == lookupKey) return;
    _guoappManifestLookupKey = lookupKey;
    final seq = ++_guoappLoadSeq;
    unawaited(hub.readGuoappManifest(active).then((manifest) {
      if (!mounted || seq != _guoappLoadSeq) return;
      final current = _resolveManifest(widget.pluginHub, widget.plugin);
      final stillVisible = current != null &&
          widget.pluginHub.isVisible(current) &&
          current.isGuoapp &&
          current.repoUrl == active.repoUrl &&
          current.id == active.id;
      setState(() {
        _guoappManifest = stillVisible ? manifest : null;
      });
    }));
  }

  void _emitFeedback(String message, {required bool isError}) {
    final cb = widget.onStatusFeedback;
    if (cb != null) {
      cb(message: message, isError: isError);
      return;
    }
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  Future<void> _copyText(String text, String successMessage) async {
    try {
      await Clipboard.setData(ClipboardData(text: text));
      _emitFeedback(successMessage, isError: false);
    } on Object catch (e) {
      _emitFeedback(
        '复制失败：${PluginHubController.formatPluginError(e)}',
        isError: true,
      );
    }
  }

  Future<void> _handleInstall(PluginManifest plugin) async {
    try {
      final installed = await widget.pluginHub.installPlugin(plugin);
      if (!mounted) return;
      if (widget.pluginHub.isVisible(installed)) {
        _emitFeedback('已安装扩展「${installed.name}」', isError: false);
      }
    } on Object catch (e) {
      _emitFeedback(
        e is PluginHubException
            ? e.message
            : PluginHubController.formatPluginError(e),
        isError: true,
      );
    }
  }

  Future<void> _handleUpdate(PluginManifest plugin) async {
    try {
      final updated = await widget.pluginHub.updatePlugin(plugin);
      if (!mounted) return;
      if (widget.pluginHub.isVisible(updated)) {
        _emitFeedback(
          '已更新「${updated.name}」至 v${updated.version}',
          isError: false,
        );
      }
    } on Object catch (e) {
      _emitFeedback(
        e is PluginHubException
            ? e.message
            : PluginHubController.formatPluginError(e),
        isError: true,
      );
    }
  }

  Future<void> _handleUninstall(PluginManifest plugin) async {
    final isLocal = PluginHubController.isLocalPlugin(plugin);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        title: Text(isLocal ? '移除本地扩展' : '卸载扩展'),
        content: Text(
          isLocal
              ? '确认移除本地扩展「${plugin.name}」？移除后将立即撤销其搜索与播放授权。'
              : '确认卸载「${plugin.name}」？卸载后将立即清除本地脚本并撤销授权，但不会删除订阅仓库。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogCtx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            key: const ValueKey('plugin_uninstall_confirm_btn'),
            onPressed: () => Navigator.of(dialogCtx).pop(true),
            child: Text(isLocal ? '移除' : '卸载'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      await widget.pluginHub.uninstallPlugin(plugin);
      if (!mounted) return;
      _emitFeedback(
        isLocal ? '已移除本地扩展「${plugin.name}」' : '已卸载「${plugin.name}」',
        isError: false,
      );
    } on Object catch (e) {
      _emitFeedback(
        e is PluginHubException
            ? e.message
            : PluginHubController.formatPluginError(e),
        isError: true,
      );
    }
  }

  Future<void> _handleToggleEnabled(PluginManifest plugin, bool next) async {
    if (_togglingEnabled) return;
    setState(() => _togglingEnabled = true);
    try {
      await widget.pluginHub.setPluginEnabled(plugin, next);
      if (!mounted) return;
      _emitFeedback(
        next ? '已启用「${plugin.name}」' : '已停用「${plugin.name}」',
        isError: false,
      );
    } on Object catch (e) {
      _emitFeedback(
        e is PluginHubException
            ? e.message
            : PluginHubController.formatPluginError(e),
        isError: true,
      );
    } finally {
      if (mounted) setState(() => _togglingEnabled = false);
    }
  }

  Future<void> _handleTogglePin(PluginManifest plugin) async {
    try {
      await widget.pluginHub.togglePluginPin(plugin);
    } on Object catch (e) {
      _emitFeedback(
        e is PluginHubException
            ? e.message
            : PluginHubController.formatPluginError(e),
        isError: true,
      );
    }
  }

  Future<void> _handleClearCache(PluginManifest plugin) async {
    if (_clearingCache) return;
    setState(() => _clearingCache = true);
    try {
      await widget.pluginHub.clearSourceCache(plugin);
      if (!mounted) return;
      _emitFeedback('已清除「${plugin.name}」的单源缓存', isError: false);
    } on Object catch (e) {
      _emitFeedback(
        e is PluginHubException
            ? e.message
            : PluginHubController.formatPluginError(e),
        isError: true,
      );
    } finally {
      if (mounted) setState(() => _clearingCache = false);
    }
  }

  String _repoLabel(PluginManifest plugin) {
    if (PluginHubController.isLocalPlugin(plugin)) return '本地自定义脚本';
    final meta = widget.pluginHub.metadataForRepo(plugin.repoUrl);
    final host = Uri.tryParse(plugin.repoUrl)?.host ?? '';
    if (host.isEmpty || host == meta.displayName) return meta.displayName;
    return '${meta.displayName} · $host';
  }

  String _capabilityLabel(String capability) => switch (capability) {
        'popular' => '热门',
        'latest' => '最新',
        'search' => '搜索',
        'detail' => '详情',
        'pages' => '漫画页',
        'streams' => '视频流',
        'lazyPages' => '按页懒解析',
        _ => capability,
      };

  List<String> _safeOriginSummary(Map<String, Object?>? origin) {
    if (origin == null) return const [];
    final parts = <String>[];
    for (final key in const ['provider', 'pkg', 'theme']) {
      final value = origin[key];
      if (value is String &&
          value.trim().isNotEmpty &&
          !value.contains('://')) {
        parts.add('$key: ${value.trim()}');
      }
    }
    final commit = origin['commit'];
    if (commit is String && commit.trim().isNotEmpty) {
      final trimmed = commit.trim();
      final shortHash = trimmed.length > 8 ? trimmed.substring(0, 8) : trimmed;
      parts.add('commit: $shortHash');
    }
    return parts;
  }

  String _formatShaPreview(String sha256) {
    if (sha256.length <= 24) return sha256;
    return '${sha256.substring(0, 14)}…${sha256.substring(sha256.length - 10)}';
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.pluginHub,
      builder: (context, _) {
        final theme = Theme.of(context);
        final colorScheme = theme.colorScheme;
        final hub = widget.pluginHub;
        final active = _resolveManifest(hub, widget.plugin);
        final extraBottom = cadenceExtraBottomClearance(context);

        if (active == null || !hub.isVisible(active)) {
          _syncGuoappManifestLoad(null, false);
          return Container(
            key: const ValueKey('extension_details_panel'),
            color: widget.isSidePane ? colorScheme.surface : null,
            child: Padding(
              padding: EdgeInsets.only(bottom: extraBottom),
              child: KeyedSubtree(
                key: const ValueKey('extension_details_hidden_notice'),
                child: AppleEmptyState(
                  icon: Icons.visibility_off_outlined,
                  title: '该扩展当前不可见',
                  description:
                      '该扩展已被移除、撤权或成人内容开关已关闭，相关详情与操作入口已自动隐藏。',
                  primaryAction: widget.onClose != null
                      ? OutlinedButton(
                          key: const ValueKey('extension_details_close_btn'),
                          onPressed: widget.onClose,
                          child: const Text('关闭详情'),
                        )
                      : null,
                ),
              ),
            ),
          );
        }

        final isLocal = PluginHubController.isLocalPlugin(active);
        final isInstalled = hub.isPluginInstalled(active);
        _syncGuoappManifestLoad(active, isInstalled);
        final isEnabled = isInstalled && hub.isPluginEnabled(active);
        final isPinned = isEnabled && hub.isPluginPinned(active);
        final isInstalling = hub.isPluginInstalling(active);
        final isUninstalling = hub.isPluginUninstalling(active);
        final actionState = hub.actionStateFor(active);
        final isBusy = isInstalling || isUninstalling || actionState.isBusy;
        final isAdult = hub.isEffectivelyAdult(active);
        final canUninstall =
            isInstalled && (isLocal || active.schemaVersion == 2);
        final matchingUpdate = hub.availableUpdates
            .where((u) =>
                u.repoUrl == active.repoUrl &&
                (u.current?.id == active.id || u.latest.id == active.id))
            .firstOrNull;
        final guoappLacksSearch = active.isGuoapp &&
            _guoappManifest != null &&
            !_guoappManifest!.supportsSearch;
        final canBrowsePopular = isInstalled &&
            isEnabled &&
            active.supportsPopular &&
            widget.onBrowsePopular != null;
        final canBrowseLatest = isInstalled &&
            isEnabled &&
            active.supportsLatest &&
            widget.onBrowseLatest != null;
        final canBrowseSearch = isInstalled &&
            isEnabled &&
            !guoappLacksSearch &&
            widget.onBrowseSearch != null;
        final originParts = _safeOriginSummary(active.origin);
        final langDisplay = ExtensionLanguageCatalog.displayName(active.lang);
        final scopeKey =
            PluginHubController.pluginKey(active.repoUrl, active.id);

        return Container(
          key: const ValueKey('extension_details_panel'),
          color: widget.isSidePane ? colorScheme.surface : null,
          child: SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(
              widget.isSidePane ? 18 : 16,
              widget.isSidePane ? 14 : 12,
              widget.isSidePane ? 18 : 16,
              24 + extraBottom,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (widget.isSidePane)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Row(
                          children: [
                            Text(
                              '扩展详情',
                              style: theme.textTheme.titleMedium?.copyWith(
                                fontSize: 16,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const Spacer(),
                            if (widget.onClose != null)
                              IconButton(
                                key: const ValueKey(
                                  'extension_details_close_btn',
                                ),
                                tooltip: '关闭详情',
                                padding: EdgeInsets.zero,
                                constraints: const BoxConstraints(
                                  minWidth: 36,
                                  minHeight: 36,
                                ),
                                onPressed: widget.onClose,
                                icon: Container(
                                  width: 28,
                                  height: 28,
                                  decoration: BoxDecoration(
                                    color: colorScheme.surfaceContainer,
                                    shape: BoxShape.circle,
                                  ),
                                  alignment: Alignment.center,
                                  child: Icon(
                                    Icons.close_rounded,
                                    size: 16,
                                    color: colorScheme.onSurfaceVariant,
                                  ),
                                ),
                              ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        const AppleHairlineDivider(),
                      ],
                    ),
                  ),
                // Header card
                AppleGroupedSection(
                  children: [
                    Padding(
                      padding: const EdgeInsets.all(16),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          ExtensionAvatar(
                            plugin: active,
                            enabled: !isInstalled || isEnabled,
                            size: 56,
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  active.name,
                                  style: theme.textTheme.titleMedium?.copyWith(
                                    fontWeight: FontWeight.w600,
                                  ),
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                const SizedBox(height: 3),
                                Text(
                                  active.id,
                                  style: theme.textTheme.bodySmall,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                const SizedBox(height: 8),
                                ExtensionMetaBadges.fromManifest(
                                  active,
                                  showNsfw: hub.showNsfw,
                                  isAdultOverride:
                                      hub.isEffectivelyAdult(active),
                                  showSourceOrigin: true,
                                  keyPrefix: 'detail_$scopeKey',
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    // 3-column metrics strip (Version | Language | Rating)
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 12,
                      ),
                      child: IntrinsicHeight(
                        child: Row(
                          children: [
                            Expanded(
                              child: _MetricColumn(
                                label: '版本',
                                value: 'v${active.version}',
                                tabular: true,
                              ),
                            ),
                            const AppleHairlineDivider(
                              axis: Axis.vertical,
                              indent: 4,
                              endIndent: 4,
                            ),
                            Expanded(
                              child: _MetricColumn(
                                label: '语言',
                                value: langDisplay,
                              ),
                            ),
                            const AppleHairlineDivider(
                              axis: Axis.vertical,
                              indent: 4,
                              endIndent: 4,
                            ),
                            Expanded(
                              child: _MetricColumn(
                                label: '分级',
                                value: isAdult
                                    ? '18+'
                                    : (active.contentWarning == 'mixed'
                                        ? '含提示'
                                        : '常规'),
                                accentColor: isAdult ? colorScheme.error : null,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
                if (actionState.phase == ExtensionActionPhase.failed &&
                    actionState.errorMessage != null) ...[
                  const SizedBox(height: 10),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 10,
                    ),
                    decoration: BoxDecoration(
                      color: colorScheme.errorContainer,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(
                      actionState.errorMessage!,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colorScheme.onErrorContainer,
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                // Primary actions (Browse / Install / Update / Uninstall)
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    if (canBrowsePopular)
                      FilledButton.tonalIcon(
                        key: const ValueKey(
                          'extension_details_browse_popular_btn',
                        ),
                        onPressed: () => widget.onBrowsePopular!(active),
                        icon: const Icon(
                          Icons.local_fire_department_outlined,
                          size: 18,
                        ),
                        label: const Text('浏览热门'),
                      ),
                    if (canBrowseLatest)
                      FilledButton.tonalIcon(
                        key: const ValueKey(
                          'extension_details_browse_latest_btn',
                        ),
                        onPressed: () => widget.onBrowseLatest!(active),
                        icon: const Icon(Icons.schedule_rounded, size: 18),
                        label: const Text('浏览最新'),
                      ),
                    if (canBrowseSearch)
                      FilledButton.tonalIcon(
                        key: const ValueKey(
                          'extension_details_browse_search_btn',
                        ),
                        onPressed: () => widget.onBrowseSearch!(active),
                        icon: const Icon(Icons.search_rounded, size: 18),
                        label: const Text('源内搜索'),
                      ),
                    if (!isInstalled &&
                        (active.type == 'video' || active.type == 'comic'))
                      FilledButton.icon(
                        key: const ValueKey('extension_details_install_btn'),
                        onPressed: isBusy
                            ? null
                            : () => unawaited(_handleInstall(active)),
                        icon: isBusy
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(Icons.download_rounded, size: 18),
                        label: Text(isBusy ? '安装中…' : '安装扩展'),
                      ),
                    if (isInstalled && matchingUpdate != null)
                      FilledButton.icon(
                        key: const ValueKey('extension_details_update_btn'),
                        onPressed: isBusy
                            ? null
                            : () => unawaited(_handleUpdate(active)),
                        icon: isBusy
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(
                                Icons.system_update_alt_rounded,
                                size: 18,
                              ),
                        label: Text('更新至 v${matchingUpdate.latest.version}'),
                      ),
                    if (canUninstall)
                      OutlinedButton.icon(
                        key: const ValueKey('extension_details_uninstall_btn'),
                        onPressed: isBusy
                            ? null
                            : () => unawaited(_handleUninstall(active)),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: colorScheme.error,
                        ),
                        icon: const Icon(
                          Icons.delete_outline_rounded,
                          size: 18,
                        ),
                        label: Text(isLocal ? '移除扩展' : '卸载扩展'),
                      ),
                  ],
                ),
                if (isInstalled) ...[
                  const SizedBox(height: 16),
                  AppleGroupedSection(
                    header: '管理与缓存',
                    dividerIndent: 16,
                    children: [
                      SwitchListTile(
                        key: const ValueKey('extension_details_enable_switch'),
                        title: const Text('启用此扩展'),
                        subtitle: Text(
                          isEnabled ? '已参与内容源浏览与搜索' : '停用后不参与浏览与搜索',
                          style: theme.textTheme.bodySmall,
                        ),
                        value: isEnabled,
                        onChanged: (_togglingEnabled || isBusy)
                            ? null
                            : (next) => unawaited(
                                  _handleToggleEnabled(active, next),
                                ),
                      ),
                      SwitchListTile(
                        key: const ValueKey('extension_details_pin_switch'),
                        title: const Text('置顶到内容源'),
                        subtitle: Text(
                          isEnabled ? '在「内容源」顶部优先展示' : '启用扩展后可置顶',
                          style: theme.textTheme.bodySmall,
                        ),
                        value: isPinned,
                        onChanged: isEnabled
                            ? (_) => unawaited(_handleTogglePin(active))
                            : null,
                      ),
                      AppleGroupedRow(
                        key: const ValueKey(
                          'extension_details_source_settings_btn',
                        ),
                        icon: Icons.tune_rounded,
                        iconBackground: colorScheme.primary,
                        title: '图源设置',
                        subtitle: '镜像域名、偏好项、内置浏览器验证与站点 Cookie',
                        showChevron: true,
                        onTap: () => unawaited(
                          showSourceSettingsSheet(
                            context,
                            plugin: active,
                            pluginHub: hub,
                            onStatusFeedback: widget.onStatusFeedback,
                          ),
                        ),
                      ),
                      ListTile(
                        key: const ValueKey(
                          'extension_details_clear_cache_btn',
                        ),
                        leading: _clearingCache
                            ? const SizedBox(
                                width: 20,
                                height: 20,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(Icons.cleaning_services_outlined),
                        title: const Text('清除单源缓存'),
                        subtitle: Text(
                          active.isGuoapp
                              ? '清理该源的本地图片、模块状态与动态域名缓存，保留安装与启停状态'
                              : '清理该源的本地图片与封面缓存，保留安装与启停状态',
                          style: theme.textTheme.bodySmall,
                        ),
                        onTap: _clearingCache
                            ? null
                            : () => unawaited(_handleClearCache(active)),
                      ),
                    ],
                  ),
                ],
                if (active.description.trim().isNotEmpty) ...[
                  const SizedBox(height: 16),
                  AppleGroupedSection(
                    header: '扩展简介',
                    children: [
                      Padding(
                        padding: const EdgeInsets.all(14),
                        child: Text(
                          active.description.trim(),
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colorScheme.onSurface,
                            height: 1.45,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
                const SizedBox(height: 16),
                AppleGroupedSection(
                  header: '扩展信息与能力',
                  children: [
                    Padding(
                      padding: const EdgeInsets.all(14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          _MetaRow(label: '所属仓库', value: _repoLabel(active)),
                          const SizedBox(height: 8),
                          _MetaRow(
                            label: '扩展规范',
                            value: 'Spec v${active.schemaVersion}',
                            tabular: true,
                          ),
                          if (active.verified != null) ...[
                            const SizedBox(height: 8),
                            _MetaRow(
                              label: '验收状态',
                              value:
                                  '${ExtensionMetaBadges.formatVerifiedLabel(active.verified!)} · ${ExtensionMetaBadges.formatVerifiedStageLabel(active.verified!.stage)}',
                              tabular: true,
                            ),
                          ],
                          if (active.isGuoapp) ...[
                            const SizedBox(height: 8),
                            const _MetaRow(
                              label: '运行引擎',
                              value: '小果兼容引擎 (guoapp)',
                            ),
                          ],
                          if (active.isGuoapp &&
                              _guoappManifest != null &&
                              hub.isVisible(active)) ...[
                            const SizedBox(height: 10),
                            Container(
                              key: const ValueKey(
                                'extension_details_guoapp_hosts',
                              ),
                              width: double.infinity,
                              padding: const EdgeInsets.all(10),
                              decoration: BoxDecoration(
                                color: colorScheme.surfaceContainer,
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    '允许访问域名（API v${_guoappManifest!.api}）',
                                    style: theme.textTheme.labelMedium,
                                  ),
                                  const SizedBox(height: 6),
                                  if (_guoappManifest!.hosts.isEmpty)
                                    Text(
                                      '无静态声明域名',
                                      style:
                                          theme.textTheme.bodySmall?.copyWith(
                                        color: colorScheme.onSurfaceVariant,
                                      ),
                                    )
                                  else
                                    Wrap(
                                      spacing: 6,
                                      runSpacing: 6,
                                      children: [
                                        for (final host
                                            in _guoappManifest!.hosts)
                                          ExtensionMicroBadge(
                                            label: host,
                                            background: colorScheme
                                                .surfaceContainerHighest,
                                            foreground: colorScheme.onSurface,
                                          ),
                                      ],
                                    ),
                                  if (_guoappManifest!.dynamicHosts != null) ...[
                                    const SizedBox(height: 6),
                                    Text(
                                      '动态域名策略：${_guoappManifest!.dynamicHosts!.isScript ? '脚本动态' : '自动发现'}（上限 ${_guoappManifest!.dynamicHosts!.max} 个）',
                                      style:
                                          theme.textTheme.bodySmall?.copyWith(
                                        color: colorScheme.onSurfaceVariant,
                                      ),
                                    ),
                                  ],
                                  if (!_guoappManifest!.supportsSearch) ...[
                                    const SizedBox(height: 8),
                                    Row(
                                      key: const ValueKey(
                                        'extension_details_guoapp_no_search_notice',
                                      ),
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Icon(
                                          Icons.info_outline_rounded,
                                          size: 16,
                                          color: colorScheme.onSurfaceVariant,
                                        ),
                                        const SizedBox(width: 6),
                                        Expanded(
                                          child: Text(
                                            '该小果源未声明搜索能力，建议浏览热门或最新',
                                            style: theme.textTheme.bodySmall
                                                ?.copyWith(
                                              color:
                                                  colorScheme.onSurfaceVariant,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ],
                                ],
                              ),
                            ),
                          ],
                          if (active.capabilities.isNotEmpty) ...[
                            const SizedBox(height: 10),
                            Text('支持能力', style: theme.textTheme.bodySmall),
                            const SizedBox(height: 6),
                            Wrap(
                              spacing: 6,
                              runSpacing: 6,
                              children: [
                                for (final cap in active.capabilities)
                                  ExtensionMicroBadge(
                                    label: _capabilityLabel(cap),
                                    background:
                                        colorScheme.surfaceContainerHighest,
                                    foreground: colorScheme.onSurface,
                                  ),
                              ],
                            ),
                          ],
                          if (active.sha256.isNotEmpty) ...[
                            const SizedBox(height: 12),
                            Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        'SHA-256 摘要',
                                        style: theme.textTheme.bodySmall,
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        _formatShaPreview(active.sha256),
                                        style: CadenceTypography.tabular(
                                          theme.textTheme.bodySmall?.copyWith(
                                                color: colorScheme.onSurface,
                                              ) ??
                                              const TextStyle(),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                TextButton.icon(
                                  key: const ValueKey(
                                    'extension_details_copy_sha_btn',
                                  ),
                                  onPressed: () => unawaited(
                                    _copyText(active.sha256, '已复制 SHA-256 摘要'),
                                  ),
                                  style: TextButton.styleFrom(
                                    minimumSize: const Size(44, 36),
                                    visualDensity: VisualDensity.compact,
                                  ),
                                  icon: const Icon(Icons.copy_rounded, size: 15),
                                  label: const Text('复制'),
                                ),
                              ],
                            ),
                          ],
                          if (originParts.isNotEmpty) ...[
                            const SizedBox(height: 10),
                            _MetaRow(
                              label: '构建溯源',
                              value: originParts.join(' · '),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    key: const ValueKey('extension_details_copy_diag_btn'),
                    onPressed: () => unawaited(
                      _copyText(
                        hub.buildSanitizedDiagnostics(active),
                        '已复制脱敏诊断信息',
                      ),
                    ),
                    icon: const Icon(Icons.assignment_outlined, size: 18),
                    label: const Text('复制脱敏诊断信息'),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _MetricColumn extends StatelessWidget {
  final String label;
  final String value;
  final bool tabular;
  final Color? accentColor;

  const _MetricColumn({
    required this.label,
    required this.value,
    this.tabular = false,
    this.accentColor,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    var valueStyle = theme.textTheme.titleSmall?.copyWith(
      color: accentColor ?? theme.colorScheme.onSurface,
    );
    if (tabular && valueStyle != null) {
      valueStyle = CadenceTypography.tabular(valueStyle);
    }
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: valueStyle,
          ),
          const SizedBox(height: 2),
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.labelSmall,
          ),
        ],
      ),
    );
  }
}

class _MetaRow extends StatelessWidget {
  final String label;
  final String value;
  final bool tabular;

  const _MetaRow({
    required this.label,
    required this.value,
    this.tabular = false,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    var valueStyle = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurface,
    );
    if (tabular && valueStyle != null) {
      valueStyle = CadenceTypography.tabular(valueStyle);
    }
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 72,
          child: Text(label, style: theme.textTheme.bodySmall),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            value,
            style: valueStyle,
          ),
        ),
      ],
    );
  }
}
