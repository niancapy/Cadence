import '../../../core/plugin/plugin_models.dart';
import '../../../core/protocol/ws_models.dart';
import '../../../theme/cadence_theme.dart';
import '../../../theme/material_compat.dart';
import '../../plugins/plugin_hub_controller.dart';

typedef PlayPluginEpisodeCallback = void Function(
  SharedMediaDescriptor descriptor,
  List<PlayLine> lines,
);

/// Opens the Plugin Hub (repository subscriptions + search + episode detail)
/// in an adaptive modal bottom sheet on mobile or spacious dialog on desktop.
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
        final tokens = dialogCtx.cadence;
        return Dialog(
          backgroundColor: tokens.surfaceCanvas,
          insetPadding: const EdgeInsets.all(28),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(tokens.radiusCard),
            side: BorderSide(color: tokens.borderDefault),
          ),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 860, maxHeight: 720),
            child: PluginHubPanel(
              pluginHub: pluginHub,
              initialQuery: initialQuery,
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
    backgroundColor: context.cadence.surfaceCanvas,
    builder: (sheetCtx) {
      return SizedBox(
        height: MediaQuery.sizeOf(sheetCtx).height * 0.88,
        child: PluginHubPanel(
          pluginHub: pluginHub,
          initialQuery: initialQuery,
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

/// Unified Plugin Repository Manager & Media Search / Episode Detail panel.
/// Supports subscribing HTTPS `index.json` repositories via `PluginRepositoryService`,
/// searching built-in demo & installed plugins, inspecting play lines/episodes,
/// and launching straight into Solo `WatchPage`.
class PluginHubPanel extends StatefulWidget {
  final PluginHubController pluginHub;
  final PlayPluginEpisodeCallback onPlayEpisode;
  final VoidCallback? onClose;
  final String initialQuery;

  const PluginHubPanel({
    super.key,
    required this.pluginHub,
    required this.onPlayEpisode,
    this.onClose,
    this.initialQuery = '',
  });

  @override
  State<PluginHubPanel> createState() => _PluginHubPanelState();
}

class _PluginHubPanelState extends State<PluginHubPanel> {
  final _repoUrlCtrl = TextEditingController();
  final _searchCtrl = TextEditingController();

  PluginManifest _selectedPlugin = PluginHubController.builtInDemoManifest;
  bool _subscribing = false;
  String? _repoError;
  String? _repoSuccess;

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

  Future<void> _subscribeRepo() async {
    setState(() {
      _subscribing = true;
      _repoError = null;
      _repoSuccess = null;
    });
    try {
      final manifests =
          await widget.pluginHub.subscribeRepository(_repoUrlCtrl.text);
      if (!mounted) return;
      _repoUrlCtrl.clear();
      setState(() {
        _repoSuccess = '订阅成功，已加载 ${manifests.length} 个视频插件';
      });
    } on PluginHubException catch (e) {
      if (mounted) setState(() => _repoError = e.message);
    } catch (e) {
      if (mounted) {
        setState(() => _repoError = PluginHubController.formatPluginError(e));
      }
    } finally {
      if (mounted) setState(() => _subscribing = false);
    }
  }

  Future<void> _refreshRepo(String repoUrl) async {
    setState(() {
      _subscribing = true;
      _repoError = null;
      _repoSuccess = null;
    });
    try {
      final manifests = await widget.pluginHub.subscribeRepository(repoUrl);
      if (!mounted) return;
      setState(() {
        _repoSuccess = '已刷新仓库索引（${manifests.length} 个插件）';
      });
    } on PluginHubException catch (e) {
      if (mounted) setState(() => _repoError = e.message);
    } finally {
      if (mounted) setState(() => _subscribing = false);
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

  @override
  void dispose() {
    widget.pluginHub.removeListener(_onHubChanged);
    _repoUrlCtrl.dispose();
    _searchCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.cadence;
    final solo = CadenceModePalette.solo;

    return SingleChildScrollView(
      key: const ValueKey('plugin_hub_panel'),
      padding: const EdgeInsets.all(22),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 840),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Header
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '本地插件源与搜片中心',
                          style: CadenceTypography.displayPage(tokens),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          '仅支持同源 HTTPS 插件仓库订阅；所有搜片与解析均在本地 QuickJS 沙箱独立完成。',
                          style: CadenceTypography.labelCaption(tokens),
                        ),
                      ],
                    ),
                  ),
                  if (widget.onClose != null)
                    IconButton(
                      tooltip: '关闭',
                      onPressed: widget.onClose,
                      icon: Icon(
                        Icons.close_rounded,
                        color: tokens.textSecondary,
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 20),

              // 1. Subscribe HTTPS Repository Card
              _buildSubscribeCard(tokens, solo),
              const SizedBox(height: 20),

              // 2. Installed & Subscribed Repositories
              _buildRepoListSection(tokens, solo),
              const SizedBox(height: 24),

              // 3. Plugin Search + Media Detail / Episode Picker
              _buildSearchAndDetailSection(tokens, solo),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSubscribeCard(CadenceTokens tokens, CadenceModePalette solo) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: tokens.surfaceCard,
        borderRadius: BorderRadius.circular(tokens.radiusCard),
        border: Border.all(color: tokens.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.link_rounded, size: 17, color: solo.accentSoft),
              const SizedBox(width: 8),
              Text(
                '订阅 HTTPS 插件仓库（index.json）',
                style: CadenceTypography.titleSection(tokens),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            '输入公开或自建仓库的 HTTPS index.json 地址，校验通过后自动授权同源脚本按需安装。',
            style: CadenceTypography.labelMicro(tokens),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: TextField(
                  key: const ValueKey('plugin_repo_url_input'),
                  controller: _repoUrlCtrl,
                  onSubmitted: (_) => _subscribing ? null : _subscribeRepo(),
                  style: CadenceTypography.bodyCompact(tokens),
                  decoration: const InputDecoration(
                    hintText: 'https://example.com/plugins/index.json',
                    isDense: true,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              FilledButton.icon(
                key: const ValueKey('plugin_repo_subscribe_btn'),
                style: FilledButton.styleFrom(
                  backgroundColor: solo.accent,
                  foregroundColor: tokens.textOnAccent,
                ),
                onPressed: _subscribing ? null : _subscribeRepo,
                icon: _subscribing
                    ? SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: tokens.textOnAccent,
                        ),
                      )
                    : const Icon(Icons.add_rounded, size: 17),
                label: const Text('订阅仓库'),
              ),
            ],
          ),
          if (_repoError != null) ...[
            const SizedBox(height: 10),
            Container(
              key: const ValueKey('plugin_repo_error_banner'),
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: tokens.semanticDanger.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(tokens.radiusSm),
                border: Border.all(
                  color: tokens.semanticDanger.withValues(alpha: 0.45),
                ),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    Icons.error_outline_rounded,
                    size: 15,
                    color: tokens.semanticDanger,
                  ),
                  const SizedBox(width: 7),
                  Expanded(
                    child: Text(
                      _repoError!,
                      style: CadenceTypography.labelCaption(
                        tokens,
                        color: tokens.semanticDanger,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
          if (_repoSuccess != null) ...[
            const SizedBox(height: 10),
            Container(
              key: const ValueKey('plugin_repo_success_banner'),
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: tokens.semanticSuccess.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(tokens.radiusSm),
                border: Border.all(
                  color: tokens.semanticSuccess.withValues(alpha: 0.45),
                ),
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.check_circle_outline_rounded,
                    size: 15,
                    color: tokens.semanticSuccess,
                  ),
                  const SizedBox(width: 7),
                  Expanded(
                    child: Text(
                      _repoSuccess!,
                      style: CadenceTypography.labelCaption(
                        tokens,
                        color: tokens.semanticSuccess,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildRepoListSection(CadenceTokens tokens, CadenceModePalette solo) {
    final repos = widget.pluginHub.repositories;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(Icons.extension_rounded, size: 16, color: solo.accentSoft),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                '已订阅仓库与插件状态 (${widget.pluginHub.allPlugins.length})',
                style: CadenceTypography.tabular(
                  CadenceTypography.titleSection(tokens),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        // Built-in offline demo source
        Container(
          key: const ValueKey('plugin_builtin_demo_card'),
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: tokens.surfaceCard,
            borderRadius: BorderRadius.circular(tokens.radiusControl),
            border: Border.all(color: tokens.borderSubtle),
          ),
          child: Row(
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: solo.accentSurface,
                  borderRadius: BorderRadius.circular(tokens.radiusSm),
                ),
                child: Icon(
                  Icons.movie_filter_rounded,
                  size: 18,
                  color: solo.accentSoft,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'mock_vod_demo · 内置开源演示源',
                      style: CadenceTypography.bodyCompact(tokens),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'v1.1.0 · 内置 3 部开源 HLS 样片，无需网络订阅即可试播与搜片',
                      style: CadenceTypography.labelMicro(tokens),
                    ),
                  ],
                ),
              ),
              _StatusTag(
                label: '离线就绪',
                color: tokens.semanticSuccess,
              ),
            ],
          ),
        ),
        for (final repo in repos) ...[
          const SizedBox(height: 10),
          Container(
            key: ValueKey('plugin_repo_card_${repo.repoUrl}'),
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: tokens.surfaceCard,
              borderRadius: BorderRadius.circular(tokens.radiusControl),
              border: Border.all(color: tokens.borderSubtle),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      Icons.verified_user_outlined,
                      size: 15,
                      color: tokens.semanticInfo,
                    ),
                    const SizedBox(width: 7),
                    Expanded(
                      child: Text(
                        repo.repoUrl,
                        style: CadenceTypography.labelCaption(
                          tokens,
                          color: tokens.textPrimary,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    IconButton(
                      tooltip: '刷新仓库索引',
                      visualDensity: VisualDensity.compact,
                      onPressed: _subscribing
                          ? null
                          : () => _refreshRepo(repo.repoUrl),
                      icon: Icon(
                        Icons.refresh_rounded,
                        size: 16,
                        color: tokens.textSecondary,
                      ),
                    ),
                    IconButton(
                      tooltip: '移除订阅',
                      visualDensity: VisualDensity.compact,
                      onPressed: () =>
                          widget.pluginHub.removeRepository(repo.repoUrl),
                      icon: Icon(
                        Icons.delete_outline_rounded,
                        size: 16,
                        color: tokens.textMuted,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: repo.plugins.map((plugin) {
                    final installed = widget.pluginHub.isPluginInstalled(plugin);
                    return Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: tokens.surfaceInput,
                        borderRadius: BorderRadius.circular(tokens.radiusSm),
                        border: Border.all(color: tokens.borderSubtle),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            '${plugin.name} (${plugin.id} v${plugin.version})',
                            style: CadenceTypography.labelCaption(
                              tokens,
                              color: tokens.textPrimary,
                            ),
                          ),
                          const SizedBox(width: 8),
                          _StatusTag(
                            label: installed ? '已安装' : '已订阅',
                            color: installed
                                ? tokens.semanticSuccess
                                : tokens.semanticInfo,
                          ),
                        ],
                      ),
                    );
                  }).toList(),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildSearchAndDetailSection(
    CadenceTokens tokens,
    CadenceModePalette solo,
  ) {
    final plugins = widget.pluginHub.allPlugins;

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: tokens.surfaceCard,
        borderRadius: BorderRadius.circular(tokens.radiusCard),
        border: Border.all(color: tokens.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.search_rounded, size: 17, color: solo.accentSoft),
              const SizedBox(width: 8),
              Text(
                '插件搜片与选集直达',
                style: CadenceTypography.titleSection(tokens),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: plugins.map((plugin) {
              final selected = plugin.id == _selectedPlugin.id &&
                  plugin.repoUrl == _selectedPlugin.repoUrl;
              return ChoiceChip(
                key: ValueKey(
                  'plugin_source_chip_${plugin.repoUrl}_${plugin.id}',
                ),
                selected: selected,
                label: Text(
                  plugin.name,
                  style: CadenceTypography.labelCaption(
                    tokens,
                    color: selected ? tokens.textOnAccent : tokens.textPrimary,
                  ),
                ),
                selectedColor: solo.accent,
                backgroundColor: tokens.surfaceInput,
                side: BorderSide(
                  color: selected ? solo.accent : tokens.borderSubtle,
                ),
                onSelected: (_) {
                  setState(() => _selectedPlugin = plugin);
                  _runSearch(_searchCtrl.text);
                },
              );
            }).toList(),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: TextField(
                  key: const ValueKey('plugin_hub_search_input'),
                  controller: _searchCtrl,
                  onSubmitted: _runSearch,
                  style: CadenceTypography.bodyCompact(tokens),
                  decoration: InputDecoration(
                    hintText: '在「${_selectedPlugin.name}」中搜索剧名…',
                    isDense: true,
                    prefixIcon: Icon(
                      Icons.search_rounded,
                      size: 17,
                      color: tokens.textMuted,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              FilledButton(
                key: const ValueKey('plugin_hub_search_btn'),
                style: FilledButton.styleFrom(
                  backgroundColor: solo.accent,
                  foregroundColor: tokens.textOnAccent,
                ),
                onPressed: _searching ? null : () => _runSearch(_searchCtrl.text),
                child: const Text('搜片'),
              ),
            ],
          ),
          const SizedBox(height: 14),

          if (_activeHit != null)
            _buildDetailView(tokens, solo, _activeHit!)
          else
            _buildSearchResultsList(tokens, solo),
        ],
      ),
    );
  }

  Widget _buildSearchResultsList(
    CadenceTokens tokens,
    CadenceModePalette solo,
  ) {
    if (_searching) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 24),
        child: Center(
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: solo.accent,
                ),
              ),
              const SizedBox(width: 10),
              Text(
                '正在通过插件检索片源…',
                style: CadenceTypography.labelCaption(tokens),
              ),
            ],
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
          color: tokens.semanticDanger.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(tokens.radiusControl),
          border: Border.all(
            color: tokens.semanticDanger.withValues(alpha: 0.4),
          ),
        ),
        child: Row(
          children: [
            Expanded(
              child: Text(
                _searchError!,
                style: CadenceTypography.labelCaption(
                  tokens,
                  color: tokens.semanticDanger,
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
        padding: const EdgeInsets.all(18),
        decoration: BoxDecoration(
          color: tokens.surfaceInput,
          borderRadius: BorderRadius.circular(tokens.radiusControl),
          border: Border.all(color: tokens.borderSubtle),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '未搜索到匹配剧目',
              style: CadenceTypography.bodyCompact(tokens),
            ),
            const SizedBox(height: 4),
            Text(
              '请更换关键词（例如搜索 “Big Buck Bunny” 或 “Sintel”）或切换其他已订阅插件源。',
              style: CadenceTypography.labelMicro(tokens),
            ),
          ],
        ),
      );
    }

    return Column(
      key: const ValueKey('plugin_hub_results'),
      children: _hits.map((hit) {
        return Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Material(
            key: ValueKey('plugin_search_hit_${hit.item.mediaId}'),
            color: tokens.surfaceInput,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(tokens.radiusControl),
              side: BorderSide(color: tokens.borderSubtle),
            ),
            child: InkWell(
              onTap: () => _openHitDetail(hit),
              borderRadius: BorderRadius.circular(tokens.radiusControl),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 11,
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.live_tv_rounded,
                      size: 18,
                      color: solo.accentSoft,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            hit.item.title,
                            style: CadenceTypography.bodyCompact(tokens),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          if (hit.item.remark.isNotEmpty)
                            Text(
                              '${hit.item.remark} · ${hit.plugin.name}',
                              style: CadenceTypography.labelMicro(tokens),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      '详情/选集',
                      style: CadenceTypography.labelCaption(
                        tokens,
                        color: solo.accentSoft,
                      ),
                    ),
                    Icon(
                      Icons.chevron_right_rounded,
                      size: 18,
                      color: tokens.textMuted,
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      }).toList(),
    );
  }

  Widget _buildDetailView(
    CadenceTokens tokens,
    CadenceModePalette solo,
    PluginSearchHit hit,
  ) {
    return Container(
      key: const ValueKey('plugin_hub_detail_panel'),
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: tokens.surfaceInput,
        borderRadius: BorderRadius.circular(tokens.radiusControl),
        border: Border.all(color: tokens.borderDefault),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              TextButton.icon(
                key: const ValueKey('plugin_detail_back_btn'),
                onPressed: () => setState(() {
                  _activeHit = null;
                  _activeDetail = null;
                  _detailError = null;
                }),
                icon: const Icon(Icons.arrow_back_rounded, size: 16),
                label: const Text('返回搜索结果'),
              ),
              const Spacer(),
              _StatusTag(label: hit.plugin.name, color: solo.accentSoft),
            ],
          ),
          const SizedBox(height: 8),
          if (_loadingDetail)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 20),
              child: Center(
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: solo.accent,
                ),
              ),
            )
          else if (_detailError != null)
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _detailError!,
                  style: CadenceTypography.labelCaption(
                    tokens,
                    color: tokens.semanticDanger,
                  ),
                ),
                const SizedBox(height: 8),
                OutlinedButton(
                  onPressed: () => _openHitDetail(hit),
                  child: const Text('重试加载详情'),
                ),
              ],
            )
          else if (_activeDetail != null) ...[
            Text(
              _activeDetail!.title.isNotEmpty
                  ? _activeDetail!.title
                  : hit.item.title,
              style: CadenceTypography.titleCard(tokens),
            ),
            if (_activeDetail!.desc.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(
                _activeDetail!.desc,
                style: CadenceTypography.labelCaption(tokens),
              ),
            ],
            const SizedBox(height: 12),
            if (_activeDetail!.lines.isEmpty)
              Text(
                '该剧目暂无可播线路',
                style: CadenceTypography.labelCaption(tokens),
              )
            else ...[
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  for (int i = 0; i < _activeDetail!.lines.length; i++)
                    ChoiceChip(
                      key: ValueKey('plugin_detail_line_$i'),
                      selected: i == _selectedLineIndex,
                      label: Text(
                        _activeDetail!.lines[i].name,
                        style: CadenceTypography.labelCaption(
                          tokens,
                          color: i == _selectedLineIndex
                              ? tokens.textOnAccent
                              : tokens.textPrimary,
                        ),
                      ),
                      selectedColor: solo.accent,
                      backgroundColor: tokens.surfaceCard,
                      side: BorderSide(
                        color: i == _selectedLineIndex
                            ? solo.accent
                            : tokens.borderSubtle,
                      ),
                      onSelected: (_) => setState(() => _selectedLineIndex = i),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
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
                    icon: Icon(
                      Icons.play_arrow_rounded,
                      size: 16,
                      color: solo.accent,
                    ),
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

class _StatusTag extends StatelessWidget {
  final String label;
  final Color color;

  const _StatusTag({
    required this.label,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    final tokens = context.cadence;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(tokens.radiusPill),
        border: Border.all(color: color.withValues(alpha: 0.4)),
      ),
      child: Text(
        label,
        style: CadenceTypography.labelMicro(tokens, color: color),
      ),
    );
  }
}
