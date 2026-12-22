import '../../../core/plugin/plugin_models.dart';
import '../../../core/protocol/ws_models.dart';
import '../../../theme/cadence_theme.dart';
import '../../../theme/material_compat.dart';
import '../../plugins/plugin_hub_controller.dart';

typedef PlayPluginEpisodeCallback = void Function(
  SharedMediaDescriptor descriptor,
  List<PlayLine> lines,
);

/// Opens the Source & Plugin Hub in a clean centered Material 3 dialog on
/// desktop or rounded modal bottom sheet on mobile.
Future<void> showPluginHubSheet(
  BuildContext context, {
  required PluginHubController pluginHub,
  required PlayPluginEpisodeCallback onPlayEpisode,
  String initialQuery = '',
}) {
  final width = MediaQuery.sizeOf(context).width;
  if (width >= 760) {
    return showDialog<void>(
      context: context,
      builder: (dialogCtx) {
        return Dialog(
          insetPadding: const EdgeInsets.all(28),
          clipBehavior: Clip.antiAlias,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 820, maxHeight: 700),
            child: PluginHubPanel(
              pluginHub: pluginHub,
              initialQuery: initialQuery,
              isModal: true,
              onClose: () => Navigator.of(dialogCtx).pop(),
              onPlayEpisode: (desc, lines) {
                Navigator.of(dialogCtx).pop();
                onPlayEpisode(desc, lines);
              },
            ),
          ),
        );
      },
    );
  }

  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (sheetCtx) {
      return SizedBox(
        height: MediaQuery.sizeOf(sheetCtx).height * 0.86,
        child: PluginHubPanel(
          pluginHub: pluginHub,
          initialQuery: initialQuery,
          isModal: true,
          onClose: () => Navigator.of(sheetCtx).pop(),
          onPlayEpisode: (desc, lines) {
            Navigator.of(sheetCtx).pop();
            onPlayEpisode(desc, lines);
          },
        ),
      );
    },
  );
}

/// Refined Sources & Subscription management panel.
/// Uses a clean grouped list + single top-right "添加订阅" dialog trigger
/// instead of stacking raw URL forms and debug metadata on screen.
class PluginHubPanel extends StatefulWidget {
  final PluginHubController pluginHub;
  final PlayPluginEpisodeCallback onPlayEpisode;
  final VoidCallback? onClose;
  final String initialQuery;
  final bool isModal;
  final Widget? trailingHeaderAction;

  const PluginHubPanel({
    super.key,
    required this.pluginHub,
    required this.onPlayEpisode,
    this.onClose,
    this.initialQuery = '',
    this.isModal = false,
    this.trailingHeaderAction,
  });

  @override
  State<PluginHubPanel> createState() => _PluginHubPanelState();
}

class _PluginHubPanelState extends State<PluginHubPanel> {
  final _searchCtrl = TextEditingController();

  PluginManifest _selectedPlugin = PluginHubController.builtInDemoManifest;
  bool _refreshing = false;
  String? _statusNotice;
  bool _statusIsError = false;

  bool _searching = false;
  String? _searchError;
  List<PluginSearchHit> _hits = const [];

  PluginSearchHit? _activeHit;
  MediaDetail? _activeDetail;
  bool _loadingDetail = false;
  String? _detailError;
  int _selectedLineIndex = 0;

  @override
  void initState() {
    super.initState();
    _searchCtrl.text = widget.initialQuery;
    widget.pluginHub.addListener(_onHubChanged);
    _runSearch(widget.initialQuery);
  }

  void _onHubChanged() {
    if (!mounted) return;
    final available = widget.pluginHub.allPlugins;
    final stillExists = available.any(
      (p) => p.id == _selectedPlugin.id && p.repoUrl == _selectedPlugin.repoUrl,
    );
    if (!stillExists) {
      _selectedPlugin = PluginHubController.builtInDemoManifest;
    }
    setState(() {});
  }

  Future<void> _openAddSubscriptionDialog() async {
    final addedCount = await showDialog<int>(
      context: context,
      builder: (_) => _AddSubscriptionDialog(pluginHub: widget.pluginHub),
    );
    if (addedCount != null && mounted) {
      setState(() {
        _statusIsError = false;
        _statusNotice = '订阅成功，已加载 $addedCount 个片源';
      });
    }
  }

  Future<void> _refreshRepo(String repoUrl) async {
    setState(() {
      _refreshing = true;
      _statusNotice = null;
    });
    try {
      final manifests = await widget.pluginHub.subscribeRepository(repoUrl);
      if (!mounted) return;
      setState(() {
        _statusIsError = false;
        _statusNotice = '已更新订阅（${manifests.length} 个片源）';
      });
    } on PluginHubException catch (e) {
      if (mounted) {
        setState(() {
          _statusIsError = true;
          _statusNotice = e.message;
        });
      }
    } finally {
      if (mounted) setState(() => _refreshing = false);
    }
  }

  Future<void> _runSearch(String query) async {
    setState(() {
      _searching = true;
      _searchError = null;
      _activeHit = null;
      _activeDetail = null;
      _detailError = null;
    });
    try {
      final results = await widget.pluginHub.search(
        query,
        plugin: _selectedPlugin,
      );
      if (!mounted) return;
      setState(() => _hits = results);
    } on PluginHubException catch (e) {
      if (mounted) setState(() => _searchError = e.message);
    } catch (e) {
      if (mounted) {
        setState(() => _searchError = PluginHubController.formatPluginError(e));
      }
    } finally {
      if (mounted) setState(() => _searching = false);
    }
  }

  Future<void> _openHitDetail(PluginSearchHit hit) async {
    setState(() {
      _activeHit = hit;
      _activeDetail = null;
      _detailError = null;
      _loadingDetail = true;
      _selectedLineIndex = 0;
    });
    try {
      final detail =
          await widget.pluginHub.getDetail(hit.plugin, hit.item.mediaId);
      if (!mounted) return;
      setState(() => _activeDetail = detail);
    } on PluginHubException catch (e) {
      if (mounted) setState(() => _detailError = e.message);
    } catch (e) {
      if (mounted) {
        setState(() => _detailError = PluginHubController.formatPluginError(e));
      }
    } finally {
      if (mounted) setState(() => _loadingDetail = false);
    }
  }

  void _playEpisode(
    PluginSearchHit hit,
    MediaDetail detail,
    int lineIndex,
    EpisodeItem ep,
  ) {
    final descriptor = SharedMediaDescriptor(
      pluginId: hit.plugin.id,
      repoUrl: hit.plugin.repoUrl,
      mediaId: hit.item.mediaId,
      lineIndex: lineIndex,
      epId: ep.epId,
      title: detail.title.isNotEmpty ? detail.title : hit.item.title,
      episodeTitle: ep.title,
      startPositionMs: 0,
    );
    widget.onPlayEpisode(descriptor, detail.lines);
  }

  String _displayRepoHost(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null || uri.host.isEmpty) return url;
    return uri.host;
  }

  @override
  void dispose() {
    widget.pluginHub.removeListener(_onHubChanged);
    _searchCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final horizontalPad = widget.isModal
        ? 24.0
        : (MediaQuery.sizeOf(context).width >= 900 ? 36.0 : 20.0);

    return SingleChildScrollView(
      key: const ValueKey('plugin_hub_panel'),
      padding: EdgeInsets.fromLTRB(
        horizontalPad,
        widget.isModal ? 22 : 28,
        horizontalPad,
        36,
      ),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1080),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      widget.isModal ? '搜索片源' : '片源',
                      style: theme.textTheme.headlineSmall,
                    ),
                  ),
                  FilledButton.tonalIcon(
                    key: const ValueKey('plugin_open_subscribe_btn'),
                    onPressed: _openAddSubscriptionDialog,
                    icon: const Icon(Icons.add_rounded, size: 18),
                    label: const Text('添加订阅'),
                  ),
                  if (widget.trailingHeaderAction != null) ...[
                    const SizedBox(width: 8),
                    widget.trailingHeaderAction!,
                  ],
                  if (widget.onClose != null) ...[
                    const SizedBox(width: 4),
                    IconButton(
                      tooltip: '关闭',
                      onPressed: widget.onClose,
                      icon: const Icon(Icons.close_rounded),
                    ),
                  ],
                ],
              ),
              if (_statusNotice != null) ...[
                const SizedBox(height: 16),
                Container(
                  key: ValueKey(
                    _statusIsError
                        ? 'plugin_repo_error_banner'
                        : 'plugin_repo_success_banner',
                  ),
                  width: double.infinity,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  decoration: BoxDecoration(
                    color: _statusIsError
                        ? colorScheme.errorContainer
                        : colorScheme.primaryContainer,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        _statusIsError
                            ? Icons.error_outline_rounded
                            : Icons.check_circle_outline_rounded,
                        size: 16,
                        color: _statusIsError
                            ? colorScheme.onErrorContainer
                            : colorScheme.onPrimaryContainer,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          _statusNotice!,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: _statusIsError
                                ? colorScheme.onErrorContainer
                                : colorScheme.onPrimaryContainer,
                          ),
                        ),
                      ),
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        onPressed: () => setState(() => _statusNotice = null),
                        icon: Icon(
                          Icons.close_rounded,
                          size: 16,
                          color: _statusIsError
                              ? colorScheme.onErrorContainer
                              : colorScheme.onPrimaryContainer,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 24),
              _buildSourcesSection(context),
              const SizedBox(height: 32),
              _buildSearchAndDetailSection(context),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSourcesSection(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final tokens = context.cadence;
    final repos = widget.pluginHub.repositories;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('已启用片源', style: theme.textTheme.titleMedium),
        const SizedBox(height: 12),
        Material(
          color: colorScheme.surfaceContainerLow,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: BorderSide(color: colorScheme.outlineVariant),
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              ListTile(
                key: const ValueKey('plugin_builtin_demo_card'),
                contentPadding:
                    const EdgeInsets.symmetric(horizontal: 18, vertical: 6),
                leading: Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    color: colorScheme.primaryContainer,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(
                    Icons.video_library_outlined,
                    size: 19,
                    color: colorScheme.onPrimaryContainer,
                  ),
                ),
                title: const Text('内置示例片库'),
                subtitle: const Text('3 部精选示例影片'),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 7,
                      height: 7,
                      decoration: BoxDecoration(
                        color: tokens.semanticSuccess,
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      '就绪',
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              for (final repo in repos) ...[
                const Divider(height: 1),
                Padding(
                  key: ValueKey('plugin_repo_card_${repo.repoUrl}'),
                  padding: const EdgeInsets.fromLTRB(18, 14, 10, 14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Container(
                            width: 38,
                            height: 38,
                            decoration: BoxDecoration(
                              color: colorScheme.secondaryContainer,
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Icon(
                              Icons.rss_feed_rounded,
                              size: 19,
                              color: colorScheme.onSecondaryContainer,
                            ),
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  _displayRepoHost(repo.repoUrl),
                                  style: theme.textTheme.titleSmall,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  '${repo.plugins.length} 个片源',
                                  style: theme.textTheme.bodySmall,
                                ),
                              ],
                            ),
                          ),
                          IconButton(
                            tooltip: '刷新订阅',
                            onPressed: _refreshing
                                ? null
                                : () => _refreshRepo(repo.repoUrl),
                            icon: const Icon(Icons.refresh_rounded, size: 19),
                          ),
                          IconButton(
                            tooltip: '移除订阅',
                            onPressed: () =>
                                widget.pluginHub.removeRepository(repo.repoUrl),
                            icon: const Icon(
                              Icons.delete_outline_rounded,
                              size: 19,
                            ),
                          ),
                        ],
                      ),
                      if (repo.plugins.isNotEmpty) ...[
                        const SizedBox(height: 10),
                        Padding(
                          padding: const EdgeInsets.only(left: 52),
                          child: Wrap(
                            spacing: 8,
                            runSpacing: 6,
                            children: repo.plugins.map((plugin) {
                              return Chip(
                                visualDensity: VisualDensity.compact,
                                label: Text(plugin.name),
                              );
                            }).toList(),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildSearchAndDetailSection(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final plugins = widget.pluginHub.allPlugins;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('片源检索', style: theme.textTheme.titleMedium),
        const SizedBox(height: 12),
        if (plugins.length > 1) ...[
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: plugins.map((plugin) {
              final selected = plugin.id == _selectedPlugin.id &&
                  plugin.repoUrl == _selectedPlugin.repoUrl;
              return ChoiceChip(
                key: ValueKey(
                  'plugin_source_chip_${plugin.repoUrl}_${plugin.id}',
                ),
                selected: selected,
                label: Text(
                  plugin.id == PluginHubController.builtInDemoManifest.id &&
                          plugin.repoUrl.isEmpty
                      ? '内置示例片库'
                      : plugin.name,
                ),
                onSelected: (_) {
                  setState(() => _selectedPlugin = plugin);
                  _runSearch(_searchCtrl.text);
                },
              );
            }).toList(),
          ),
          const SizedBox(height: 12),
        ],
        Row(
          children: [
            Expanded(
              child: TextField(
                key: const ValueKey('plugin_hub_search_input'),
                controller: _searchCtrl,
                onSubmitted: _runSearch,
                decoration: InputDecoration(
                  hintText: '搜索影片名称…',
                  prefixIcon: const Icon(Icons.search_rounded, size: 19),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(999),
                    borderSide: BorderSide(color: colorScheme.outlineVariant),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(999),
                    borderSide: BorderSide(color: colorScheme.outlineVariant),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(999),
                    borderSide:
                        BorderSide(color: colorScheme.primary, width: 1.5),
                  ),
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 11,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 10),
            FilledButton(
              key: const ValueKey('plugin_hub_search_btn'),
              onPressed: _searching ? null : () => _runSearch(_searchCtrl.text),
              child: const Text('搜索'),
            ),
          ],
        ),
        const SizedBox(height: 16),
        if (_activeHit != null)
          _buildDetailView(context, _activeHit!)
        else
          _buildSearchResultsList(context),
      ],
    );
  }

  Widget _buildSearchResultsList(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    if (_searching) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 28),
        child: Center(
          child: SizedBox(
            width: 20,
            height: 20,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
        ),
      );
    }

    if (_searchError != null) {
      return Container(
        key: const ValueKey('plugin_hub_search_error'),
        width: double.infinity,
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: colorScheme.errorContainer,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(
          children: [
            Expanded(
              child: Text(
                _searchError!,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colorScheme.onErrorContainer,
                ),
              ),
            ),
            const SizedBox(width: 10),
            OutlinedButton(
              onPressed: () => _runSearch(_searchCtrl.text),
              child: const Text('重试'),
            ),
          ],
        ),
      );
    }

    if (_hits.isEmpty) {
      return Container(
        key: const ValueKey('plugin_hub_empty_search'),
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 28),
        decoration: BoxDecoration(
          color: colorScheme.surfaceContainerLow,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: colorScheme.outlineVariant),
        ),
        child: Column(
          children: [
            Text('未搜索到匹配影片', style: theme.textTheme.titleSmall),
            const SizedBox(height: 4),
            Text(
              '尝试更换关键词或切换其他片源',
              style: theme.textTheme.bodySmall,
            ),
          ],
        ),
      );
    }

    return Material(
      key: const ValueKey('plugin_hub_results'),
      color: colorScheme.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: colorScheme.outlineVariant),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          for (int i = 0; i < _hits.length; i++) ...[
            if (i > 0) const Divider(height: 1),
            ListTile(
              key: ValueKey('plugin_search_hit_${_hits[i].item.mediaId}'),
              contentPadding:
                  const EdgeInsets.symmetric(horizontal: 18, vertical: 4),
              onTap: () => _openHitDetail(_hits[i]),
              title: Text(
                _hits[i].item.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: _hits[i].item.remark.isNotEmpty
                  ? Text(
                      _hits[i].item.remark,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    )
                  : null,
              trailing: Icon(
                Icons.chevron_right_rounded,
                size: 20,
                color: colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildDetailView(BuildContext context, PluginSearchHit hit) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Container(
      key: const ValueKey('plugin_hub_detail_panel'),
      width: double.infinity,
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: colorScheme.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextButton.icon(
            key: const ValueKey('plugin_detail_back_btn'),
            onPressed: () => setState(() {
              _activeHit = null;
              _activeDetail = null;
              _detailError = null;
            }),
            style: TextButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 8),
            ),
            icon: const Icon(Icons.arrow_back_rounded, size: 16),
            label: const Text('返回列表'),
          ),
          const SizedBox(height: 8),
          if (_loadingDetail)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 20),
              child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
            )
          else if (_detailError != null)
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _detailError!,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colorScheme.error,
                  ),
                ),
                const SizedBox(height: 10),
                OutlinedButton(
                  onPressed: () => _openHitDetail(hit),
                  child: const Text('重试'),
                ),
              ],
            )
          else if (_activeDetail != null) ...[
            Text(
              _activeDetail!.title.isNotEmpty
                  ? _activeDetail!.title
                  : hit.item.title,
              style: theme.textTheme.titleLarge,
            ),
            if (_activeDetail!.desc.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(
                _activeDetail!.desc,
                style: theme.textTheme.bodySmall,
              ),
            ],
            const SizedBox(height: 16),
            if (_activeDetail!.lines.isEmpty)
              Text('暂无可播线路', style: theme.textTheme.bodySmall)
            else ...[
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (int i = 0; i < _activeDetail!.lines.length; i++)
                    ChoiceChip(
                      key: ValueKey('plugin_detail_line_$i'),
                      selected: i == _selectedLineIndex,
                      label: Text(_activeDetail!.lines[i].name),
                      onSelected: (_) =>
                          setState(() => _selectedLineIndex = i),
                    ),
                ],
              ),
              const SizedBox(height: 14),
              Wrap(
                spacing: 10,
                runSpacing: 10,
                children: _activeDetail!
                    .lines[_selectedLineIndex.clamp(
                        0, _activeDetail!.lines.length - 1)]
                    .episodes
                    .map((ep) {
                  return OutlinedButton.icon(
                    key: ValueKey('plugin_detail_ep_${ep.epId}'),
                    onPressed: () => _playEpisode(
                      hit,
                      _activeDetail!,
                      _selectedLineIndex,
                      ep,
                    ),
                    icon: const Icon(Icons.play_arrow_rounded, size: 17),
                    label: Text(ep.title.isNotEmpty ? ep.title : ep.epId),
                  );
                }).toList(),
              ),
            ],
          ],
        ],
      ),
    );
  }
}

/// Focused dialog for adding an HTTPS plugin repository subscription.
class _AddSubscriptionDialog extends StatefulWidget {
  final PluginHubController pluginHub;

  const _AddSubscriptionDialog({required this.pluginHub});

  @override
  State<_AddSubscriptionDialog> createState() => _AddSubscriptionDialogState();
}

class _AddSubscriptionDialogState extends State<_AddSubscriptionDialog> {
  final _urlCtrl = TextEditingController();
  bool _subscribing = false;
  String? _error;

  @override
  void dispose() {
    _urlCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    setState(() {
      _subscribing = true;
      _error = null;
    });
    try {
      final manifests = await widget.pluginHub.subscribeRepository(_urlCtrl.text);
      if (!mounted) return;
      Navigator.of(context).pop(manifests.length);
    } on PluginHubException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (e) {
      if (mounted) {
        setState(() => _error = PluginHubController.formatPluginError(e));
      }
    } finally {
      if (mounted) setState(() => _subscribing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return AlertDialog(
      title: const Text('添加片源订阅'),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              key: const ValueKey('plugin_repo_url_input'),
              controller: _urlCtrl,
              autofocus: true,
              onSubmitted: (_) => _subscribing ? null : _submit(),
              decoration: const InputDecoration(
                labelText: '订阅地址',
                hintText: 'https://example.com/plugins/index.json',
              ),
            ),
            if (_error != null) ...[
              const SizedBox(height: 12),
              Container(
                key: const ValueKey('plugin_repo_error_banner'),
                width: double.infinity,
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                decoration: BoxDecoration(
                  color: colorScheme.errorContainer,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  _error!,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colorScheme.onErrorContainer,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _subscribing ? null : () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          key: const ValueKey('plugin_repo_subscribe_btn'),
          onPressed: _subscribing ? null : _submit,
          child: _subscribing
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Text('添加'),
        ),
      ],
    );
  }
}
