import 'dart:async';

import '../../../core/platform/site_webview_bridge.dart';
import '../../../core/plugin/plugin_models.dart';
import '../../../theme/apple_hig_widgets.dart';
import '../../../theme/cadence_theme.dart';
import '../../../theme/material_compat.dart';
import '../plugin_hub_controller.dart';
import 'extension_meta_badges.dart';

/// Opens the Apple HIG per-source settings view adaptively:
/// - Desktop wide (`>= 840dp`): centered Apple HIG modal dialog.
/// - Mobile / narrow (`< 840dp`): pushed [SourceSettingsPage] respecting
///   Android 48dp 3-button navigation bar clearance.
Future<void> showSourceSettingsSheet(
  BuildContext context, {
  required PluginManifest plugin,
  required PluginHubController pluginHub,
  void Function({required String message, required bool isError})?
      onStatusFeedback,
  VoidCallback? onWebViewCompleted,
}) {
  if (!pluginHub.isVisible(plugin)) {
    return Future<void>.value();
  }
  final isWideDesktop = MediaQuery.sizeOf(context).width >= 840;
  if (isWideDesktop) {
    return showDialog<void>(
      context: context,
      builder: (dialogCtx) {
        final cs = Theme.of(dialogCtx).colorScheme;
        return Dialog(
          backgroundColor: cs.surface,
          insetPadding: const EdgeInsets.all(24),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
          ),
          clipBehavior: Clip.antiAlias,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520, maxHeight: 720),
            child: SourceSettingsSheet(
              plugin: plugin,
              pluginHub: pluginHub,
              isDialog: true,
              onClose: () => Navigator.of(dialogCtx).maybePop(),
              onStatusFeedback: onStatusFeedback,
              onWebViewCompleted: onWebViewCompleted,
            ),
          ),
        );
      },
    );
  }
  return Navigator.of(context).push<void>(
    MaterialPageRoute<void>(
      builder: (_) => SourceSettingsPage(
        plugin: plugin,
        pluginHub: pluginHub,
        onStatusFeedback: onStatusFeedback,
        onWebViewCompleted: onWebViewCompleted,
      ),
    ),
  );
}

/// Mobile pushed route wrapper for [SourceSettingsSheet] with `< 260×120`
/// warm-up guard, 48dp Android nav clearance, and immediate NSFW auto-close.
class SourceSettingsPage extends StatefulWidget {
  final PluginManifest plugin;
  final PluginHubController pluginHub;
  final void Function({required String message, required bool isError})?
      onStatusFeedback;
  final VoidCallback? onWebViewCompleted;

  const SourceSettingsPage({
    super.key,
    required this.plugin,
    required this.pluginHub,
    this.onStatusFeedback,
    this.onWebViewCompleted,
  });

  @override
  State<SourceSettingsPage> createState() => _SourceSettingsPageState();
}

class _SourceSettingsPageState extends State<SourceSettingsPage> {
  ModalRoute<dynamic>? _ownRoute;
  bool _closeScheduled = false;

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
  void didUpdateWidget(covariant SourceSettingsPage oldWidget) {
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

  PluginManifest _effectivePlugin() {
    return widget.pluginHub.installedManifestFor(widget.plugin) ??
        widget.pluginHub.catalogManifestFor(widget.plugin) ??
        widget.plugin;
  }

  void _onHubChanged() {
    if (!mounted) return;
    final active = _effectivePlugin();
    if (!widget.pluginHub.isVisible(active)) {
      if (!_closeScheduled) {
        _closeScheduled = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          final route = _ownRoute;
          if (route != null && route.isActive && !route.isFirst) {
            Navigator.of(context).removeRoute(route);
          }
        });
      }
    } else {
      _closeScheduled = false;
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
        final active = _effectivePlugin();
        final visible = widget.pluginHub.isVisible(active);
        return Scaffold(
          key: const ValueKey('source_settings_page'),
          appBar: AppBar(
            leading: IconButton(
              key: const ValueKey('source_settings_back_btn'),
              tooltip: '返回',
              onPressed: () => Navigator.of(context).maybePop(),
              icon: const Icon(Icons.arrow_back_rounded),
            ),
            title: Text(
              visible ? '${active.name} · 图源设置' : '图源设置',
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
            child: SourceSettingsSheet(
              plugin: active,
              pluginHub: widget.pluginHub,
              isDialog: false,
              onClose: () => Navigator.of(context).maybePop(),
              onStatusFeedback: widget.onStatusFeedback,
              onWebViewCompleted: widget.onWebViewCompleted,
            ),
          ),
        );
      },
    );
  }
}

/// Apple HIG Inset Grouped per-source settings form rendering:
/// - Auto-synthesized top `_mirror` ("站点镜像域名") select when `mirrors` is non-empty
/// - Declared `select`, `switch`, `text`, and `secret` preferences using
///   [AppleGroupedSection], [AppleGroupedRow], [CupertinoSwitch], and
///   [AppleGroupedTextField] (never Material floating outline borders)
/// - Host standard actions: open in native WebView, clear site cookies &
///   WebView data, and reset settings to defaults.
class SourceSettingsSheet extends StatefulWidget {
  final PluginManifest plugin;
  final PluginHubController pluginHub;
  final bool isDialog;
  final VoidCallback? onClose;
  final void Function({required String message, required bool isError})?
      onStatusFeedback;
  final VoidCallback? onWebViewCompleted;

  const SourceSettingsSheet({
    super.key,
    required this.plugin,
    required this.pluginHub,
    this.isDialog = false,
    this.onClose,
    this.onStatusFeedback,
    this.onWebViewCompleted,
  });

  @override
  State<SourceSettingsSheet> createState() => _SourceSettingsSheetState();
}

class _SourceSettingsSheetState extends State<SourceSettingsSheet> {
  ModalRoute<dynamic>? _ownRoute;
  bool _closeScheduled = false;

  bool _loading = true;
  bool _busy = false;
  String? _feedbackMessage;
  bool _feedbackIsError = false;

  final Map<String, Object?> _values = <String, Object?>{};
  final Map<String, TextEditingController> _textControllers =
      <String, TextEditingController>{};
  final Set<String> _secretKeys = <String>{};
  final Set<String> _dirtyTextKeys = <String>{};
  final Set<String> _revealedSecrets = <String>{};
  int _loadSeq = 0;

  PluginManifest get _activePlugin =>
      widget.pluginHub.installedManifestFor(widget.plugin) ??
      widget.pluginHub.catalogManifestFor(widget.plugin) ??
      widget.plugin;

  List<PluginPreferenceSpec> get _orderedPreferences {
    final effective = _activePlugin.effectivePreferences;
    final mirrors = effective.where((s) => s.key == '_mirror').toList();
    final others = effective.where((s) => s.key != '_mirror').toList();
    return [...mirrors, ...others];
  }

  String _displayLabel(PluginPreferenceSpec spec) =>
      spec.key == '_mirror' ? '站点镜像域名' : spec.label;

  @override
  void initState() {
    super.initState();
    widget.pluginHub.addListener(_onHubChanged);
    _syncControllers();
    unawaited(_loadSettings());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _ownRoute = ModalRoute.of(context);
  }

  @override
  void didUpdateWidget(covariant SourceSettingsSheet oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.pluginHub != widget.pluginHub) {
      oldWidget.pluginHub.removeListener(_onHubChanged);
      widget.pluginHub.addListener(_onHubChanged);
    }
    if (oldWidget.plugin.repoUrl != widget.plugin.repoUrl ||
        oldWidget.plugin.id != widget.plugin.id) {
      _scrubSecretMemory();
      _syncControllers();
      unawaited(_loadSettings());
    }
  }

  @override
  void dispose() {
    widget.pluginHub.removeListener(_onHubChanged);
    _scrubSecretMemory(clearAllTextControllers: true);
    for (final ctrl in _textControllers.values) {
      ctrl.dispose();
    }
    _textControllers.clear();
    _secretKeys.clear();
    super.dispose();
  }

  void _scrubSecretMemory({
    bool clearAllTextControllers = false,
    bool resetDirtyTextToSaved = false,
  }) {
    _loadSeq++;
    final secretKeys = <String>{
      ..._secretKeys,
      for (final spec in _orderedPreferences)
        if (spec.type == 'secret') spec.key,
    };
    for (final key in secretKeys) {
      _textControllers[key]?.clear();
      _values.remove(key);
    }
    if (resetDirtyTextToSaved) {
      for (final spec in _orderedPreferences) {
        if (spec.type == 'text') {
          final ctrl = _textControllers[spec.key];
          if (ctrl != null) {
            final saved = _values[spec.key] ?? spec.defaultValue;
            ctrl.text = saved is String ? saved : '';
          }
        }
      }
    }
    if (clearAllTextControllers) {
      for (final ctrl in _textControllers.values) {
        ctrl.clear();
      }
    }
    _revealedSecrets.clear();
    _dirtyTextKeys.clear();
  }

  void _handleClose() {
    _scrubSecretMemory();
    widget.onClose?.call();
  }

  void _syncControllers() {
    final activeKeys = <String>{};
    for (final spec in _orderedPreferences) {
      if (spec.type == 'text' || spec.type == 'secret') {
        activeKeys.add(spec.key);
        if (spec.type == 'secret') {
          _secretKeys.add(spec.key);
        }
        _textControllers.putIfAbsent(
          spec.key,
          () => TextEditingController(
            text: spec.defaultValue is String ? spec.defaultValue as String : '',
          ),
        );
      }
    }
    final staleKeys = _textControllers.keys
        .where((k) => !activeKeys.contains(k))
        .toList();
    for (final k in staleKeys) {
      final stale = _textControllers.remove(k);
      stale?.clear();
      stale?.dispose();
      _secretKeys.remove(k);
      _dirtyTextKeys.remove(k);
      _revealedSecrets.remove(k);
    }
  }

  void _onHubChanged() {
    if (!mounted) return;
    if (!widget.pluginHub.isVisible(_activePlugin)) {
      _scrubSecretMemory();
      if (widget.isDialog && !_closeScheduled) {
        _closeScheduled = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          final route = _ownRoute;
          if (route != null && route.isActive && !route.isFirst) {
            Navigator.of(context).removeRoute(route);
          } else {
            widget.onClose?.call();
          }
        });
      }
    } else {
      _closeScheduled = false;
    }
    setState(() {});
  }

  void _emitFeedback(String message, {bool isError = false}) {
    if (mounted) {
      setState(() {
        _feedbackMessage = message;
        _feedbackIsError = isError;
      });
    }
    widget.onStatusFeedback?.call(message: message, isError: isError);
  }

  Future<void> _loadSettings() async {
    final plugin = _activePlugin;
    if (!widget.pluginHub.isVisible(plugin)) {
      if (mounted) setState(() => _loading = false);
      return;
    }
    final seq = ++_loadSeq;
    if (mounted) setState(() => _loading = true);
    try {
      final loaded = await widget.pluginHub.readSourceSettings(plugin);
      if (!mounted || seq != _loadSeq || !widget.pluginHub.isVisible(plugin)) {
        return;
      }
      _values
        ..clear()
        ..addAll(loaded);
      _dirtyTextKeys.clear();
      for (final spec in _orderedPreferences) {
        if (spec.type == 'text' || spec.type == 'secret') {
          final ctrl = _textControllers[spec.key];
          if (ctrl != null) {
            final value = loaded[spec.key] ?? spec.defaultValue;
            ctrl.text = value is String ? value : '';
          }
        }
      }
      setState(() => _loading = false);
    } on StateError catch (e) {
      if (!mounted || seq != _loadSeq) return;
      setState(() => _loading = false);
      _emitFeedback(_formatSettingsError(e, isSecret: true), isError: true);
    } on Object catch (e) {
      if (!mounted || seq != _loadSeq) return;
      setState(() => _loading = false);
      final hasSecret = _orderedPreferences.any((s) => s.type == 'secret');
      _emitFeedback(
        hasSecret
            ? _formatSettingsError(e, isSecret: true)
            : '读取图源设置失败：${PluginHubController.formatPluginError(e)}',
        isError: true,
      );
    }
  }

  static String _formatSettingsError(
    Object error, {
    bool isSecret = false,
    String? label,
  }) {
    if (error is StateError) {
      final msg = error.message;
      if (msg.contains('Secret storage unavailable')) {
        return '当前设备未启用密文安全存储，暂无法读取或保存密文配置';
      }
      if (msg.contains('Secret storage failed')) {
        return '密文安全存储加解密失败，请稍后重试';
      }
      return '图源设置操作失败，请稍后重试';
    }
    if (error is FormatException && error.message.contains('Invalid secret')) {
      return '密文配置格式无效，请清除站点数据或重置设置后重试';
    }
    if (isSecret) {
      return '密文安全存储加解密失败，请稍后重试';
    }
    final prefix = label != null ? '保存「$label」失败：' : '图源设置操作失败：';
    return '$prefix${PluginHubController.formatPluginError(error)}';
  }

  Future<void> _savePreference(PluginPreferenceSpec spec, Object value) async {
    final plugin = _activePlugin;
    if (!widget.pluginHub.isVisible(plugin)) return;
    setState(() => _busy = true);
    try {
      await widget.pluginHub.saveSourceSetting(plugin, spec.key, value);
      if (!mounted) return;
      if (!widget.pluginHub.isVisible(plugin)) {
        _scrubSecretMemory();
        return;
      }
      setState(() {
        _values[spec.key] = value;
        _dirtyTextKeys.remove(spec.key);
      });
      _emitFeedback('已保存「${_displayLabel(spec)}」');
    } on Object catch (e) {
      if (!mounted) return;
      _emitFeedback(
        _formatSettingsError(
          e,
          isSecret: spec.type == 'secret',
          label: _displayLabel(spec),
        ),
        isError: true,
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _saveAllTextPreferences() async {
    final plugin = _activePlugin;
    if (!widget.pluginHub.isVisible(plugin)) return;
    final textSpecs = _orderedPreferences
        .where((s) => s.type == 'text' || s.type == 'secret')
        .toList();
    final targets = _dirtyTextKeys.isEmpty
        ? textSpecs.where((s) => s.type == 'text').toList()
        : textSpecs.where((s) => _dirtyTextKeys.contains(s.key)).toList();
    if (targets.isEmpty) {
      _emitFeedback('设置已保存');
      return;
    }

    setState(() => _busy = true);
    var savedCount = 0;
    String? firstError;
    try {
      for (final spec in targets) {
        final text = _textControllers[spec.key]?.text ?? '';
        try {
          await widget.pluginHub.saveSourceSetting(plugin, spec.key, text);
          if (!mounted) return;
          if (!widget.pluginHub.isVisible(plugin)) {
            _scrubSecretMemory();
            return;
          }
          _values[spec.key] = text;
          _dirtyTextKeys.remove(spec.key);
          savedCount++;
        } on Object catch (e) {
          firstError ??= _formatSettingsError(
            e,
            isSecret: spec.type == 'secret',
            label: _displayLabel(spec),
          );
        }
      }
      if (!mounted) return;
      if (firstError != null) {
        _emitFeedback(firstError, isError: true);
      } else if (savedCount > 0) {
        _emitFeedback('已保存图源设置');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _openSelectPicker(PluginPreferenceSpec spec) async {
    final current =
        (_values[spec.key] ?? spec.defaultValue) as String?;
    final chosen = await showModalBottomSheet<String>(
      context: context,
      useSafeArea: true,
      builder: (sheetCtx) {
        final cs = Theme.of(sheetCtx).colorScheme;
        final extraBottom = cadenceExtraBottomClearance(sheetCtx);
        return SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              AppleSheetHeader(
                title: _displayLabel(spec),
                subtitle: spec.description,
                onClose: () => Navigator.of(sheetCtx).pop(),
              ),
              Flexible(
                child: SingleChildScrollView(
                  padding: EdgeInsets.fromLTRB(16, 12, 16, 20 + extraBottom),
                  child: AppleGroupedSection(
                    children: [
                      for (final opt in spec.options)
                        AppleGroupedRow(
                          key: ValueKey(
                            'source_pref_option_${spec.key}_${opt.value}',
                          ),
                          title: opt.label,
                          selected: opt.value == current,
                          trailing: opt.value == current
                              ? Icon(
                                  Icons.check_rounded,
                                  size: 19,
                                  color: cs.primary,
                                )
                              : null,
                          onTap: () => Navigator.of(sheetCtx).pop(opt.value),
                        ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
    if (chosen == null || !mounted || chosen == current) return;
    await _savePreference(spec, chosen);
  }

  Future<void> _handleOpenWebView() async {
    final plugin = _activePlugin;
    if (_busy || !widget.pluginHub.isVisible(plugin)) return;
    setState(() => _busy = true);
    try {
      final result = await widget.pluginHub.openSourceInWebView(plugin);
      if (!mounted || !widget.pluginHub.isVisible(plugin)) return;
      switch (result.status) {
        case SiteWebViewStatus.completed:
          _emitFeedback('已完成内置浏览器会话，可返回刷新或重试');
          widget.onWebViewCompleted?.call();
        case SiteWebViewStatus.cancelled:
          _emitFeedback('已关闭内置浏览器');
        case SiteWebViewStatus.unavailable:
          _emitFeedback('当前平台暂不支持内置浏览器', isError: true);
        case SiteWebViewStatus.error:
          _emitFeedback(
            result.errorMessage ?? '无法打开内置浏览器，请检查站点地址',
            isError: true,
          );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _handleClearSiteData() async {
    final plugin = _activePlugin;
    if (_busy || !widget.pluginHub.isVisible(plugin)) return;
    setState(() {
      _busy = true;
      _scrubSecretMemory(resetDirtyTextToSaved: true);
    });
    try {
      final result = await widget.pluginHub.clearSourceSiteData(plugin);
      if (!mounted) return;
      if (result.status == SiteWebViewStatus.error) {
        _emitFeedback(
          '已清除本地 Cookie、登录会话令牌与归档缓存分区，内置浏览器数据清理返回异常（${result.errorCode ?? 'error'}）',
          isError: true,
        );
      } else {
        _emitFeedback('已清除「${plugin.name}」的站点 Cookie、登录会话令牌、内置浏览器数据与归档缓存分区');
      }
    } on Object catch (e) {
      if (!mounted) return;
      _emitFeedback(
        '清除站点数据失败：${PluginHubController.formatPluginError(e)}',
        isError: true,
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _handleResetSettings() async {
    final plugin = _activePlugin;
    if (_busy || !widget.pluginHub.isVisible(plugin)) return;
    setState(() {
      _busy = true;
      _scrubSecretMemory();
    });
    try {
      await widget.pluginHub.resetSourceSettings(plugin);
      if (!mounted || !widget.pluginHub.isVisible(plugin)) return;
      _scrubSecretMemory();
      await _loadSettings();
      if (!mounted) return;
      _emitFeedback('已恢复「${plugin.name}」的默认设置');
    } on Object catch (e) {
      if (!mounted) return;
      _emitFeedback(
        '恢复默认设置失败：${PluginHubController.formatPluginError(e)}',
        isError: true,
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _selectedOptionLabel(PluginPreferenceSpec spec) {
    final current = (_values[spec.key] ?? spec.defaultValue) as String?;
    if (current != null) {
      for (final opt in spec.options) {
        if (opt.value == current) return opt.label;
      }
      return current;
    }
    return spec.options.isNotEmpty ? spec.options.first.label : '未选择';
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < 260 || constraints.maxHeight < 120) {
          return const SizedBox.shrink();
        }
        return _buildContent(context);
      },
    );
  }

  Widget _buildContent(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final tokens = context.cadence;
    final plugin = _activePlugin;
    final mq = MediaQuery.of(context);
    final extraBottom =
        mq.padding.bottom + cadenceExtraBottomClearance(context);

    if (!widget.pluginHub.isVisible(plugin)) {
      return KeyedSubtree(
        key: const ValueKey('source_settings_hidden_notice'),
        child: Padding(
          padding: EdgeInsets.only(bottom: extraBottom),
          child: AppleEmptyState(
            icon: Icons.visibility_off_outlined,
            title: '该图源当前不可见',
            description: '成人内容开关已关闭或该图源已被撤权，设置页已自动隐藏。',
            primaryAction: widget.onClose != null
                ? OutlinedButton(
                    onPressed: _handleClose,
                    child: const Text('关闭'),
                  )
                : null,
          ),
        ),
      );
    }

    final specs = _orderedPreferences;
    final hasTextOrSecret =
        specs.any((s) => s.type == 'text' || s.type == 'secret');

    final bodyScroll = SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(16, 12, 16, 24 + extraBottom),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_feedbackMessage != null) ...[
            Container(
              key: const ValueKey('source_settings_feedback_banner'),
              margin: const EdgeInsets.only(bottom: 12),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: _feedbackIsError
                    ? cs.errorContainer
                    : cs.primaryContainer.withValues(alpha: 0.65),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: _feedbackIsError
                      ? cs.error.withValues(alpha: 0.30)
                      : cs.primary.withValues(alpha: 0.22),
                  width: CadenceTokens.hairlineWidth,
                ),
              ),
              child: Row(
                children: [
                  Icon(
                    _feedbackIsError
                        ? Icons.error_outline_rounded
                        : Icons.check_circle_outline_rounded,
                    size: 17,
                    color: _feedbackIsError
                        ? cs.onErrorContainer
                        : cs.onPrimaryContainer,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      _feedbackMessage!,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: _feedbackIsError
                            ? cs.onErrorContainer
                            : cs.onPrimaryContainer,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
          if (_loading)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 28),
              child: Center(
                child: SizedBox(
                  width: 22,
                  height: 22,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              ),
            )
          else ...[
            if (specs.isNotEmpty) ...[
              AppleGroupedSection(
                key: const ValueKey('source_settings_prefs_section'),
                header: '图源偏好设置',
                headerTrailing: hasTextOrSecret
                    ? TextButton(
                        key: const ValueKey('source_settings_save_btn'),
                        onPressed: _busy
                            ? null
                            : () => unawaited(_saveAllTextPreferences()),
                        style: TextButton.styleFrom(
                          minimumSize: const Size(44, 30),
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        child: const Text('保存输入'),
                      )
                    : null,
                dividerIndent: 16,
                children: [
                  for (final spec in specs) _buildPreferenceWidget(spec, cs),
                ],
              ),
              const SizedBox(height: 16),
            ],
            AppleGroupedSection(
              key: const ValueKey('source_settings_actions_section'),
              header: '站点会话与数据',
              footer:
                  '内置浏览器仅在原生隔离会话中保留站点状态，不会导出或传输 HttpOnly Cookie。清除站点数据将同步清理 Cookie、登录会话令牌、内置浏览器数据与归档缓存分区，并清空当前页面内存中的密文输入。',
              dividerIndent: 56,
              children: [
                AppleGroupedRow(
                  key: const ValueKey('source_settings_open_webview_row'),
                  icon: Icons.open_in_browser_rounded,
                  iconBackground: cs.primary,
                  title: '在内置浏览器中打开（验证 / 登录）',
                  subtitle: '完成安全验证或站点登录后返回刷新即可',
                  showChevron: true,
                  onTap: _busy ? null : () => unawaited(_handleOpenWebView()),
                ),
                AppleGroupedRow(
                  key: const ValueKey('source_settings_clear_site_data_row'),
                  icon: Icons.cookie_outlined,
                  iconBackground: tokens.semanticWarning,
                  title: '清除站点数据',
                  subtitle: '同步清空该图源的 Cookie、登录会话令牌、内置浏览器数据与归档缓存分区',
                  onTap: _busy ? null : () => unawaited(_handleClearSiteData()),
                ),
                AppleGroupedRow(
                  key: const ValueKey('source_settings_reset_row'),
                  icon: Icons.restore_rounded,
                  iconBackground: cs.error,
                  title: '恢复默认设置',
                  titleColor: cs.error,
                  subtitle: '重置该图源的所有偏好项与镜像选择',
                  onTap: _busy ? null : () => unawaited(_handleResetSettings()),
                ),
              ],
            ),
          ],
        ],
      ),
    );

    if (widget.isDialog) {
      return KeyedSubtree(
        key: const ValueKey('source_settings_sheet'),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AppleSheetHeader(
              title: '${plugin.name} · 图源设置',
              subtitle: plugin.baseUrl.isNotEmpty ? plugin.baseUrl : null,
              badge: ExtensionMetaBadges.fromManifest(
                plugin,
                showNsfw: widget.pluginHub.showNsfw,
                isAdultOverride: widget.pluginHub.isEffectivelyAdult(plugin),
                showMediaType: false,
                showLanguage: false,
                singleLine: true,
                compact: true,
              ),
              showGrabber: false,
              onClose: widget.onClose != null ? _handleClose : null,
            ),
            Flexible(child: bodyScroll),
          ],
        ),
      );
    }

    return KeyedSubtree(
      key: const ValueKey('source_settings_sheet'),
      child: bodyScroll,
    );
  }

  Widget _buildPreferenceWidget(PluginPreferenceSpec spec, ColorScheme cs) {
    switch (spec.type) {
      case 'select':
        return AppleGroupedRow(
          key: ValueKey('source_pref_select_${spec.key}'),
          title: _displayLabel(spec),
          subtitle: spec.description,
          trailingText: _selectedOptionLabel(spec),
          showChevron: true,
          onTap: _busy ? null : () => unawaited(_openSelectPicker(spec)),
        );
      case 'switch':
        final current =
            (_values[spec.key] ?? spec.defaultValue ?? false) == true;
        return AppleGroupedRow(
          title: _displayLabel(spec),
          subtitle: spec.description,
          trailing: CupertinoSwitch(
            key: ValueKey('source_pref_switch_${spec.key}'),
            value: current,
            activeTrackColor: cs.primary,
            onChanged: _busy
                ? null
                : (next) => unawaited(_savePreference(spec, next)),
          ),
        );
      case 'text':
        final ctrl = _textControllers.putIfAbsent(
          spec.key,
          () => TextEditingController(),
        );
        return AppleGroupedTextField(
          fieldKey: ValueKey('source_pref_text_${spec.key}'),
          controller: ctrl,
          label: _displayLabel(spec),
          hintText: '请输入${_displayLabel(spec)}',
          helperText: spec.description,
          enabled: !_busy,
          onChanged: (_) => _dirtyTextKeys.add(spec.key),
          onSubmitted: (value) => unawaited(_savePreference(spec, value)),
        );
      case 'secret':
        _secretKeys.add(spec.key);
        final ctrl = _textControllers.putIfAbsent(
          spec.key,
          () => TextEditingController(),
        );
        final revealed = _revealedSecrets.contains(spec.key);
        return AppleGroupedTextField(
          fieldKey: ValueKey('source_pref_secret_${spec.key}'),
          controller: ctrl,
          label: _displayLabel(spec),
          hintText: '请输入${_displayLabel(spec)}（加密存储）',
          helperText: spec.description,
          enabled: !_busy,
          obscureText: !revealed,
          suffixIcon: IconButton(
            key: ValueKey('source_pref_secret_toggle_${spec.key}'),
            tooltip: revealed
                ? '隐藏${_displayLabel(spec)}'
                : '显示${_displayLabel(spec)}',
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
            onPressed: _busy
                ? null
                : () => setState(() {
                      if (revealed) {
                        _revealedSecrets.remove(spec.key);
                      } else {
                        _revealedSecrets.add(spec.key);
                      }
                    }),
            icon: Semantics(
              toggled: revealed,
              child: Icon(
                revealed
                    ? Icons.visibility_off_outlined
                    : Icons.visibility_outlined,
                size: 19,
                color: cs.onSurfaceVariant,
              ),
            ),
          ),
          onChanged: (_) => _dirtyTextKeys.add(spec.key),
          onSubmitted: (value) => unawaited(_savePreference(spec, value)),
        );
      default:
        return AppleGroupedRow(
          title: _displayLabel(spec),
          subtitle: spec.description,
        );
    }
  }
}
