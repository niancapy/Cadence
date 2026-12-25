import 'dart:async';
import 'dart:convert';
import 'dart:io' show FileSystemException;
import 'dart:math' as math;

import 'package:dio/dio.dart';

import '../../../core/plugin/guoapp_models.dart';
import '../../../core/plugin/js_plugin_runtime.dart' show PluginCallError;
import '../../../core/plugin/plugin_models.dart';
import '../../../theme/cadence_theme.dart';
import '../../../theme/material_compat.dart';
import '../../home/widgets/space_cards.dart';
import '../plugin_hub_controller.dart';
import 'extension_store_widgets.dart';

const int _maxManifestUtf8Bytes = 64 * 1024;
const int _maxMainJsUtf8Bytes = 4 * 1024 * 1024;

final RegExp _controlCharsPattern = RegExp(r'[\x00-\x1f\x7f]');
final RegExp _whitespacePattern = RegExp(r'\s');
final RegExp _sensitiveLeakPattern = RegExp(
  r'(?:https?|file|ftp|ws|wss)://|[A-Za-z]:\\|\\\\|/(?:Users|home|tmp|var|etc|opt|mnt)/|\b(?:authorization|cookie|set-cookie|bearer|x-api-key|x-auth-token)\b|token=',
  caseSensitive: false,
);

/// Supported zero-dependency input modes for importing a `guoapp` video module.
enum GuoappImportMode { zipUrl, pasteSource, localZipPath }

/// Parsed security preview returned before the user confirms local import.
@immutable
class GuoappImportPreview {
  final GuoappModuleBundle bundle;
  final String sourceHint;
  final bool willOverwriteExisting;
  final String? existingVersion;

  const GuoappImportPreview({
    required this.bundle,
    required this.sourceHint,
    this.willOverwriteExisting = false,
    this.existingVersion,
  });
}

typedef GuoappPrepareZipUrlCallback = Future<GuoappImportPreview> Function(
  String httpsUrl,
);
typedef GuoappPreparePasteCallback = Future<GuoappImportPreview> Function({
  required String manifestJson,
  required String mainJs,
});
typedef GuoappPrepareLocalPathCallback = Future<GuoappImportPreview> Function(
  String filePath,
);
typedef GuoappCommitImportCallback = Future<PluginManifest> Function(
  GuoappModuleBundle bundle,
);

/// Validates an HTTPS `.zip` module download URL for real-time form feedback.
///
/// Returns `null` when valid, or a concise Chinese validation message.
String? validateGuoappZipUrl(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) {
    return '请输入 HTTPS .zip 模块包链接';
  }
  if (_controlCharsPattern.hasMatch(trimmed) ||
      _whitespacePattern.hasMatch(trimmed) ||
      trimmed.contains(r'\')) {
    return '链接包含非法字符或空白，请检查后重试';
  }
  final uri = Uri.tryParse(trimmed);
  if (uri == null || uri.scheme.isEmpty) {
    return '仅支持 HTTPS 链接，请使用 https:// 开头的地址';
  }
  if (uri.scheme.toLowerCase() != 'https') {
    return '仅支持 HTTPS 链接（已拒绝非加密协议）';
  }
  if (uri.host.isEmpty) {
    return '链接缺少有效域名，请检查后重试';
  }
  if (uri.userInfo.isNotEmpty) {
    return '链接不允许包含账号或凭证信息';
  }
  if (uri.hasFragment) {
    return '链接不允许包含 # 锚点片段';
  }
  if (uri.hasPort && (uri.port <= 0 || uri.port > 65535)) {
    return '链接端口无效，请检查后重试';
  }
  return null;
}

/// Validates pasted `manifest.json` content using Track A's strict parser.
///
/// Returns `null` when valid, or a sanitized Chinese validation message.
String? validateGuoappManifestJson(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) {
    return '请粘贴 manifest.json 内容';
  }
  if (utf8.encode(trimmed).length > _maxManifestUtf8Bytes) {
    return 'manifest.json 超过 64 KiB 大小上限';
  }
  try {
    GuoappManifest.parse(trimmed);
    return null;
  } on FormatException catch (error) {
    return _mapManifestFormatError(error.message);
  }
}

/// Validates pasted `main.js` script source.
///
/// Returns `null` when valid, or a concise Chinese validation message.
String? validateGuoappMainJs(String raw) {
  if (raw.trim().isEmpty) {
    return '请粘贴 main.js 脚本代码';
  }
  if (utf8.encode(raw).length > _maxMainJsUtf8Bytes) {
    return 'main.js 超过 4 MiB 大小上限';
  }
  return null;
}

/// Normalizes a desktop local `.zip` file path by trimming whitespace and a
/// single matching pair of outer quotes copied from OS file explorers.
String normalizeGuoappLocalZipPath(String raw) {
  var value = raw.trim();
  if (value.length >= 2) {
    final first = value.codeUnitAt(0);
    final last = value.codeUnitAt(value.length - 1);
    if ((first == 0x22 && last == 0x22) || (first == 0x27 && last == 0x27)) {
      value = value.substring(1, value.length - 1).trim();
    }
  }
  return value;
}

/// Validates a desktop local `.zip` file path without introducing file-picker
/// dependencies.
String? validateGuoappLocalZipPath(String raw) {
  final normalized = normalizeGuoappLocalZipPath(raw);
  if (normalized.isEmpty) {
    return '请输入本机 .zip 模块包路径';
  }
  if (_controlCharsPattern.hasMatch(normalized)) {
    return '文件路径包含非法控制字符，请检查后重试';
  }
  final lower = normalized.toLowerCase();
  if (lower.startsWith('http://') || lower.startsWith('https://')) {
    return '检测到网络链接，请切换至「HTTPS 链接」模式导入';
  }
  if (!lower.endsWith('.zip')) {
    return '仅支持 .zip 后缀的模块压缩包路径';
  }
  return null;
}

/// Sanitizes any preparation or commit error into a concise Chinese message
/// without leaking URLs, local paths, cookies, tokens, or raw stack traces.
String sanitizeGuoappImportError(Object error) {
  if (error is PluginCallError) {
    return error.failure.message;
  }
  if (error is TimeoutException) {
    return '操作超时，请检查网络连接后重试';
  }
  if (error is DioException) {
    if (error.type == DioExceptionType.cancel) {
      return '已取消导入操作';
    }
    final statusCode = error.response?.statusCode;
    if (statusCode != null) {
      return '下载模块包失败（HTTP $statusCode），请确认链接可访问';
    }
    return '网络请求失败，请检查网络连接后重试';
  }
  if (error is FileSystemException) {
    return '无法读取本机压缩包文件，请检查路径是否存在及访问权限';
  }
  if (error is FormatException) {
    return _mapFormatError(error.message);
  }
  if (error is StateError) {
    final lower = error.message.toLowerCase();
    if (lower.contains('nsfw') || lower.contains('adult')) {
      return '当前未开启「显示 NSFW」，已禁止导入限制级模块';
    }
    return '当前状态不允许导入该模块，请稍后重试';
  }
  if (error is PluginHubException) {
    final trimmed = error.message.trim();
    if (trimmed.isNotEmpty &&
        !_controlCharsPattern.hasMatch(trimmed) &&
        !_sensitiveLeakPattern.hasMatch(trimmed)) {
      return trimmed;
    }
    return '导入失败，请检查模块内容后重试';
  }
  return '导入失败，请检查模块内容或网络状态后重试';
}

String _mapManifestFormatError(String rawMessage) {
  final msg = rawMessage.toLowerCase();
  if (msg.contains('exceeds 64 kib') || msg.contains('byte length')) {
    return 'manifest.json 超过 64 KiB 大小上限';
  }
  if (msg.contains('manifest json') || msg.contains('json object')) {
    return 'manifest.json 不是合法的 JSON 对象，请检查语法';
  }
  if (msg.contains('module id')) {
    return 'manifest.json 缺少有效的模块标识（仅支持小写字母、数字、下划线或短横线）';
  }
  if (msg.contains('module name')) {
    return 'manifest.json 缺少有效的模块名称';
  }
  if (msg.contains('module version')) {
    return 'manifest.json 版本号格式无效（需为 x.y.z）';
  }
  if (msg.contains('runtime')) {
    return 'manifest.json 的 runtime 必须为 "js"';
  }
  if (msg.contains('module api')) {
    return 'manifest.json 的 api 仅支持 1 或 2';
  }
  if (msg.contains('adult')) {
    return 'manifest.json 缺少合法的 adult 布尔分级标记';
  }
  if (msg.contains('dynamichosts')) {
    return 'manifest.json 的 dynamicHosts 配置无效（仅 API v2 支持）';
  }
  if (msg.contains('host')) {
    return 'manifest.json 的 hosts 域名配置无效或为空';
  }
  if (msg.contains('capability') || msg.contains('capabilities')) {
    return 'manifest.json 包含当前不支持的能力声明';
  }
  if (msg.contains('baseurl')) {
    return 'manifest.json 的 baseUrl 格式无效';
  }
  if (msg.contains('description')) {
    return 'manifest.json 的描述字段包含非法字符';
  }
  return 'manifest.json 格式或字段校验未通过，请检查必填字段';
}

String _mapFormatError(String rawMessage) {
  final msg = rawMessage.toLowerCase();
  if (msg.contains('sha-256') || msg.contains('sha256')) {
    return '模块完整性校验失败（SHA-256 不匹配），已阻止导入';
  }
  if (msg.contains('crc')) {
    return '压缩包文件已损坏（CRC32 校验失败）';
  }
  if (msg.contains('zip-slip') ||
      msg.contains('zip-bomb') ||
      msg.contains('traversal') ||
      msg.contains('symlink') ||
      msg.contains('encrypted') ||
      msg.contains('central directory') ||
      msg.contains('archive') ||
      msg.contains('zip')) {
    return '模块压缩包格式无效或未通过安全校验（需包含 manifest.json 与 main.js）';
  }
  if (msg.contains('exceeds') ||
      msg.contains('limit') ||
      msg.contains('too large') ||
      msg.contains('mib') ||
      msg.contains('kib')) {
    return '模块文件超过安全大小上限，已拒绝导入';
  }
  if (msg.contains('ssrf') ||
      msg.contains('blocked') ||
      msg.contains('loopback') ||
      msg.contains('private') ||
      msg.contains('public ip')) {
    return '目标地址未通过安全策略校验，已拦截访问';
  }
  if (msg.contains('https')) {
    return '仅支持 HTTPS 链接，请检查地址后重试';
  }
  if (msg.contains('adult') || msg.contains('nsfw')) {
    return '当前未开启「显示 NSFW」，已禁止导入限制级模块';
  }
  if (msg.contains('utf-8')) {
    return '模块文件编码无效，请确认 manifest.json 与 main.js 为 UTF-8 编码';
  }
  if (msg.contains('main.js')) {
    return 'main.js 脚本内容无效或不符合小果模块规范';
  }
  if (msg.contains('manifest') ||
      msg.contains('json') ||
      msg.contains('dynamichosts') ||
      msg.contains('module ')) {
    return _mapManifestFormatError(rawMessage);
  }
  return '模块格式校验失败，请检查文件内容后重试';
}

String _guoappCapabilityLabel(String capability) => switch (capability) {
      'search' => '搜索',
      'account' => '账号登录',
      'suggestions' => '搜索建议',
      'recommendations' => '推荐',
      'danmaku' => '弹幕',
      'devices' => '设备',
      'rankings' => '排行榜',
      'seasons' => '分季',
      'cover' => '封面',
      'coverDecrypt' => '封面解密',
      'metadata' => '元数据',
      'catalogState' => '目录状态',
      'mediaAuth' => '媒体鉴权',
      _ => capability,
    };

String _sanitizeSourceHint(String raw) {
  final cleaned = raw.replaceAll(_controlCharsPattern, '').trim();
  return cleaned;
}

/// Security preview card displayed after a `guoapp` module has been parsed and
/// before the user confirms import.
class GuoappModulePreviewCard extends StatelessWidget {
  final GuoappImportPreview preview;
  final bool showNsfw;

  const GuoappModulePreviewCard({
    super.key,
    required this.preview,
    required this.showNsfw,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final tokens = context.cadence;
    final isDark = theme.brightness == Brightness.dark;
    final manifest = preview.bundle.manifest;
    final isAdultBlocked = manifest.adult && !showNsfw;
    final dynamicPolicy = manifest.dynamicHosts;
    final safeSourceHint = _sanitizeSourceHint(preview.sourceHint);

    return Container(
      key: const ValueKey('guoapp_preview_card'),
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: cs.surfaceContainerLow,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          // Header: name + media/API/NSFW micro-badges
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: cs.primaryContainer,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(
                  Icons.movie_outlined,
                  size: 19,
                  color: cs.onPrimaryContainer,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      manifest.name,
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 4),
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        ExtensionMicroBadge.mediaType(context, 'video'),
                        ExtensionMicroBadge(
                          label: '小果 API v${manifest.api}',
                          background: cs.secondaryContainer,
                          foreground: cs.onSecondaryContainer,
                        ),
                        ExtensionMicroBadge(
                          label: 'v${manifest.version}',
                          background: cs.surfaceContainerHigh,
                          foreground: cs.onSurfaceVariant,
                        ),
                        if (manifest.adult)
                          Container(
                            key: const ValueKey('guoapp_preview_nsfw_badge'),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: cs.errorContainer,
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              '限制级 · NSFW',
                              style: theme.textTheme.labelSmall?.copyWith(
                                fontSize: 10.5,
                                fontWeight: FontWeight.w700,
                                color: cs.onErrorContainer,
                                height: 1.2,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          // Compact metadata summary
          Wrap(
            spacing: 12,
            runSpacing: 4,
            children: [
              Text(
                '标识：${manifest.id}',
                style: CadenceTypography.tabular(
                  (theme.textTheme.bodySmall ?? const TextStyle()).copyWith(
                    color: cs.onSurfaceVariant,
                  ),
                ),
              ),
              if (safeSourceHint.isNotEmpty)
                Text(
                  '来源：$safeSourceHint',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: cs.onSurfaceVariant,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
            ],
          ),
          if (manifest.description.trim().isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              manifest.description.trim(),
              style: theme.textTheme.bodySmall?.copyWith(
                color: cs.onSurface,
              ),
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
            ),
          ],
          if (preview.willOverwriteExisting) ...[
            const SizedBox(height: 10),
            Container(
              key: const ValueKey('guoapp_preview_overwrite_hint'),
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: cs.primaryContainer.withValues(alpha: 0.65),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    Icons.sync_alt_rounded,
                    size: 16,
                    color: cs.onPrimaryContainer,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      preview.existingVersion != null &&
                              preview.existingVersion!.trim().isNotEmpty
                          ? '已存在同标识本地扩展（v${preview.existingVersion!.trim()}），确认后将覆盖更新为 v${manifest.version}'
                          : '已存在同标识本地扩展，确认后将覆盖现有版本',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: cs.onPrimaryContainer,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
          if (manifest.capabilities.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(
              '声明能力',
              style: theme.textTheme.labelMedium?.copyWith(
                color: cs.onSurfaceVariant,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final cap in manifest.capabilities)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 7,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: cs.surfaceContainerHigh,
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      _guoappCapabilityLabel(cap),
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                  ),
              ],
            ),
          ],
          // Declared network hosts allowlist
          const SizedBox(height: 10),
          Row(
            children: [
              Icon(
                Icons.public_rounded,
                size: 15,
                color: cs.onSurfaceVariant,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  '声明访问域名（${manifest.hosts.length}）',
                  style: CadenceTypography.tabular(
                    (theme.textTheme.labelMedium ?? const TextStyle()).copyWith(
                      color: cs.onSurfaceVariant,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Container(
            key: const ValueKey('guoapp_preview_hosts_list'),
            width: double.infinity,
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: cs.surfaceContainer,
              borderRadius: BorderRadius.circular(10),
            ),
            child: manifest.hosts.isEmpty
                ? Text(
                    '未声明静态域名（仅允许通过脚本动态域名策略访问）',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: cs.onSurfaceVariant,
                    ),
                  )
                : Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final host in manifest.hosts)
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: cs.surfaceContainerHighest,
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            host,
                            style: theme.textTheme.bodySmall?.copyWith(
                              fontFamily: 'monospace',
                              fontSize: 11.5,
                              color: cs.onSurface,
                            ),
                          ),
                        ),
                    ],
                  ),
          ),
          if (dynamicPolicy != null) ...[
            const SizedBox(height: 10),
            Container(
              key: const ValueKey('guoapp_preview_dynamic_warning'),
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
              decoration: BoxDecoration(
                color: tokens.semanticWarning.withValues(
                  alpha: isDark ? 0.18 : 0.12,
                ),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    Icons.warning_amber_rounded,
                    size: 17,
                    color: tokens.semanticWarning,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '动态域名访问提示',
                          style: theme.textTheme.labelMedium?.copyWith(
                            color: tokens.semanticWarning,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '该模块启用了${dynamicPolicy.isScript ? '脚本动态域名' : '自动发现备用域名'}'
                          '（上限 ${dynamicPolicy.max} 个，'
                          '${dynamicPolicy.httpsOnly ? '仅 HTTPS' : '允许 HTTP'}，'
                          '${dynamicPolicy.includeSubdomains ? '含子域名' : '精确匹配'}），'
                          '运行期仍受本机安全策略保护。',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: cs.onSurface,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
          if (manifest.requiresAccount) ...[
            const SizedBox(height: 10),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
              decoration: BoxDecoration(
                color: cs.surfaceContainerHigh,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    Icons.info_outline_rounded,
                    size: 16,
                    color: cs.onSurfaceVariant,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '该模块声明需要站点账号登录，当前版本暂不支持站点账号登录功能。',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
          if (isAdultBlocked) ...[
            const SizedBox(height: 10),
            Container(
              key: const ValueKey('guoapp_preview_nsfw_blocked_banner'),
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 10),
              decoration: BoxDecoration(
                color: cs.errorContainer,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    Icons.block_rounded,
                    size: 17,
                    color: cs.onErrorContainer,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '当前未开启「显示 NSFW」，已禁止导入该限制级影视源。请先开启「显示 NSFW」后再试。',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: cs.onErrorContainer,
                        fontWeight: FontWeight.w500,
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
}

/// Multi-mode zero-dependency UI panel for importing a `guoapp` video module
/// (HTTPS `.zip` URL / Paste `manifest.json` + `main.js` / Desktop local `.zip`
/// path) with mandatory security preview (hosts, `dynamicHosts` risk, NSFW
/// badge & blocking).
class GuoappImportPanel extends StatefulWidget {
  final bool showNsfw;
  final bool enableLocalPathMode;
  final GuoappPrepareZipUrlCallback onPrepareZipUrl;
  final GuoappPreparePasteCallback onPreparePaste;
  final GuoappPrepareLocalPathCallback? onPrepareLocalPath;
  final GuoappCommitImportCallback onCommitImport;
  final ValueChanged<PluginManifest> onImported;
  final VoidCallback? onCancel;

  const GuoappImportPanel({
    super.key,
    required this.showNsfw,
    this.enableLocalPathMode = true,
    required this.onPrepareZipUrl,
    required this.onPreparePaste,
    this.onPrepareLocalPath,
    required this.onCommitImport,
    required this.onImported,
    this.onCancel,
  });

  @override
  State<GuoappImportPanel> createState() => _GuoappImportPanelState();
}

class _GuoappImportPanelState extends State<GuoappImportPanel> {
  final TextEditingController _zipUrlCtrl = TextEditingController();
  final TextEditingController _manifestCtrl = TextEditingController();
  final TextEditingController _mainJsCtrl = TextEditingController();
  final TextEditingController _localPathCtrl = TextEditingController();

  GuoappImportMode _mode = GuoappImportMode.zipUrl;
  GuoappImportPreview? _preview;
  bool _preparing = false;
  bool _committing = false;
  int _operationGen = 0;

  bool _zipUrlTouched = false;
  bool _manifestTouched = false;
  bool _mainJsTouched = false;
  bool _localPathTouched = false;

  String? _zipUrlFieldError;
  String? _manifestFieldError;
  String? _mainJsFieldError;
  String? _localPathFieldError;
  String? _bannerError;

  bool get _hasLocalPathMode =>
      widget.enableLocalPathMode && widget.onPrepareLocalPath != null;

  bool get _busy => _preparing || _committing;

  @override
  void didUpdateWidget(covariant GuoappImportPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_hasLocalPathMode && _mode == GuoappImportMode.localZipPath) {
      _mode = GuoappImportMode.zipUrl;
      _preview = null;
      _bannerError = null;
    }
    // If NSFW visibility was turned off mid-commit for an adult preview,
    // invalidate the in-flight commit so it cannot fire onImported.
    if (oldWidget.showNsfw &&
        !widget.showNsfw &&
        _committing &&
        (_preview?.bundle.manifest.adult ?? false)) {
      _operationGen++;
      _committing = false;
      _bannerError = '当前未开启「显示 NSFW」，已中止导入限制级模块';
    }
  }

  @override
  void dispose() {
    _operationGen++;
    _zipUrlCtrl.dispose();
    _manifestCtrl.dispose();
    _mainJsCtrl.dispose();
    _localPathCtrl.dispose();
    super.dispose();
  }

  void _selectMode(GuoappImportMode next) {
    if (_busy || next == _mode) return;
    if (next == GuoappImportMode.localZipPath && !_hasLocalPathMode) return;
    setState(() {
      _mode = next;
      _preview = null;
      _bannerError = null;
    });
  }

  void _onZipUrlChanged(String value) {
    final trimmed = value.trim();
    final touched = _zipUrlTouched || trimmed.isNotEmpty;
    final fieldErr =
        touched && trimmed.isNotEmpty ? validateGuoappZipUrl(value) : null;
    setState(() {
      _zipUrlTouched = touched;
      _zipUrlFieldError = fieldErr;
      _bannerError = null;
      _preview = null;
    });
  }

  void _onManifestChanged(String value) {
    final trimmed = value.trim();
    final touched = _manifestTouched || trimmed.isNotEmpty;
    final fieldErr = touched && trimmed.isNotEmpty
        ? validateGuoappManifestJson(value)
        : null;
    setState(() {
      _manifestTouched = touched;
      _manifestFieldError = fieldErr;
      _bannerError = null;
      _preview = null;
    });
  }

  void _onMainJsChanged(String value) {
    final trimmed = value.trim();
    final touched = _mainJsTouched || trimmed.isNotEmpty;
    final fieldErr =
        touched && trimmed.isNotEmpty ? validateGuoappMainJs(value) : null;
    setState(() {
      _mainJsTouched = touched;
      _mainJsFieldError = fieldErr;
      _bannerError = null;
      _preview = null;
    });
  }

  void _onLocalPathChanged(String value) {
    final trimmed = value.trim();
    final touched = _localPathTouched || trimmed.isNotEmpty;
    final fieldErr =
        touched && trimmed.isNotEmpty ? validateGuoappLocalZipPath(value) : null;
    setState(() {
      _localPathTouched = touched;
      _localPathFieldError = fieldErr;
      _bannerError = null;
      _preview = null;
    });
  }

  String? _validateCurrentMode() {
    switch (_mode) {
      case GuoappImportMode.zipUrl:
        final err = validateGuoappZipUrl(_zipUrlCtrl.text);
        _zipUrlTouched = true;
        _zipUrlFieldError = err;
        return err;
      case GuoappImportMode.pasteSource:
        final manifestErr = validateGuoappManifestJson(_manifestCtrl.text);
        final mainJsErr = validateGuoappMainJs(_mainJsCtrl.text);
        _manifestTouched = true;
        _mainJsTouched = true;
        _manifestFieldError = manifestErr;
        _mainJsFieldError = mainJsErr;
        return manifestErr ?? mainJsErr;
      case GuoappImportMode.localZipPath:
        final err = validateGuoappLocalZipPath(_localPathCtrl.text);
        _localPathTouched = true;
        _localPathFieldError = err;
        return err;
    }
  }

  Future<void> _handlePreparePreview() async {
    if (_busy) return;
    final validationError = _validateCurrentMode();
    if (validationError != null) {
      setState(() {
        _preview = null;
        _bannerError = validationError;
      });
      return;
    }

    final gen = ++_operationGen;
    setState(() {
      _preparing = true;
      _bannerError = null;
      _preview = null;
    });

    try {
      final GuoappImportPreview preview;
      switch (_mode) {
        case GuoappImportMode.zipUrl:
          preview = await widget.onPrepareZipUrl(_zipUrlCtrl.text.trim());
        case GuoappImportMode.pasteSource:
          preview = await widget.onPreparePaste(
            manifestJson: _manifestCtrl.text.trim(),
            mainJs: _mainJsCtrl.text,
          );
        case GuoappImportMode.localZipPath:
          final callback = widget.onPrepareLocalPath;
          if (callback == null) {
            throw const PluginHubException('当前平台不支持本机路径导入');
          }
          preview = await callback(
            normalizeGuoappLocalZipPath(_localPathCtrl.text),
          );
      }
      if (!mounted || gen != _operationGen) return;
      setState(() {
        _preparing = false;
        _preview = preview;
        _bannerError = null;
      });
    } catch (error) {
      if (!mounted || gen != _operationGen) return;
      setState(() {
        _preparing = false;
        _preview = null;
        _bannerError = sanitizeGuoappImportError(error);
      });
    }
  }

  Future<void> _handleCommitImport() async {
    if (_busy) return;
    final preview = _preview;
    if (preview == null) return;
    if (preview.bundle.manifest.adult && !widget.showNsfw) {
      setState(() {
        _bannerError = '当前未开启「显示 NSFW」，已禁止导入限制级模块';
      });
      return;
    }

    final gen = ++_operationGen;
    setState(() {
      _committing = true;
      _bannerError = null;
    });

    try {
      final imported = await widget.onCommitImport(preview.bundle);
      if (!mounted || gen != _operationGen) return;
      if (preview.bundle.manifest.adult && !widget.showNsfw) {
        setState(() {
          _committing = false;
          _bannerError = '当前未开启「显示 NSFW」，已中止导入限制级模块';
        });
        return;
      }
      setState(() => _committing = false);
      widget.onImported(imported);
    } catch (error) {
      if (!mounted || gen != _operationGen) return;
      setState(() {
        _committing = false;
        _bannerError = sanitizeGuoappImportError(error);
      });
    }
  }

  void _handleCancel() {
    _operationGen++;
    if (_busy) {
      setState(() {
        _preparing = false;
        _committing = false;
      });
    }
    widget.onCancel?.call();
  }

  Widget _buildModeSelector(BuildContext context, double availableWidth) {
    final compact = availableWidth < 360;
    final segments = <ButtonSegment<GuoappImportMode>>[
      ButtonSegment<GuoappImportMode>(
        value: GuoappImportMode.zipUrl,
        icon: compact ? null : const Icon(Icons.link_rounded, size: 16),
        label: const Text(
          'HTTPS 链接',
          key: ValueKey('guoapp_mode_zip_url'),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      ),
      ButtonSegment<GuoappImportMode>(
        value: GuoappImportMode.pasteSource,
        icon: compact ? null : const Icon(Icons.code_rounded, size: 16),
        label: const Text(
          '粘贴源码',
          key: ValueKey('guoapp_mode_paste'),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      ),
      if (_hasLocalPathMode)
        ButtonSegment<GuoappImportMode>(
          value: GuoappImportMode.localZipPath,
          icon: compact ? null : const Icon(Icons.folder_zip_outlined, size: 16),
          label: const Text(
            '本机路径',
            key: ValueKey('guoapp_mode_local_path'),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
    ];

    return SizedBox(
      width: double.infinity,
      child: SegmentedButton<GuoappImportMode>(
        showSelectedIcon: false,
        style: ButtonStyle(
          visualDensity: VisualDensity.compact,
          padding: WidgetStatePropertyAll(
            EdgeInsets.symmetric(horizontal: compact ? 6 : 10, vertical: 8),
          ),
        ),
        segments: segments,
        selected: {_mode},
        onSelectionChanged: _busy
            ? null
            : (selected) {
                if (selected.isNotEmpty) {
                  _selectMode(selected.first);
                }
              },
      ),
    );
  }

  Widget _buildActiveModeInputs(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;

    switch (_mode) {
      case GuoappImportMode.zipUrl:
        return TextField(
          key: const ValueKey('guoapp_zip_url_input'),
          controller: _zipUrlCtrl,
          enabled: !_busy,
          keyboardType: TextInputType.url,
          onChanged: _onZipUrlChanged,
          onSubmitted: (_) => unawaited(_handlePreparePreview()),
          decoration: InputDecoration(
            labelText: '模块包 HTTPS 链接',
            hintText: 'https://example.com/modules/demo.zip',
            helperText: '仅支持 HTTPS 压缩包链接，导入前将自动解压并校验安全声明',
            helperMaxLines: 2,
            errorText: _zipUrlFieldError,
            errorMaxLines: 2,
          ),
        );
      case GuoappImportMode.pasteSource:
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              key: const ValueKey('guoapp_manifest_input'),
              controller: _manifestCtrl,
              enabled: !_busy,
              minLines: 3,
              maxLines: 6,
              onChanged: _onManifestChanged,
              style: theme.textTheme.bodySmall?.copyWith(
                color: cs.onSurface,
                fontFamily: 'monospace',
              ),
              decoration: InputDecoration(
                labelText: 'manifest.json',
                hintText:
                    '{"id":"demo","name":"示例影视源","version":"1.0.0","runtime":"js","api":1,"adult":false,"hosts":["api.example.com"]}',
                alignLabelWithHint: true,
                errorText: _manifestFieldError,
                errorMaxLines: 2,
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              key: const ValueKey('guoapp_main_js_input'),
              controller: _mainJsCtrl,
              enabled: !_busy,
              minLines: 4,
              maxLines: 7,
              onChanged: _onMainJsChanged,
              style: theme.textTheme.bodySmall?.copyWith(
                color: cs.onSurface,
                fontFamily: 'monospace',
              ),
              decoration: InputDecoration(
                labelText: 'main.js',
                hintText: '粘贴小果影视源模块的 main.js 脚本代码…',
                alignLabelWithHint: true,
                errorText: _mainJsFieldError,
                errorMaxLines: 2,
              ),
            ),
          ],
        );
      case GuoappImportMode.localZipPath:
        return TextField(
          key: const ValueKey('guoapp_local_path_input'),
          controller: _localPathCtrl,
          enabled: !_busy,
          onChanged: _onLocalPathChanged,
          onSubmitted: (_) => unawaited(_handlePreparePreview()),
          decoration: InputDecoration(
            labelText: '本机 .zip 文件路径',
            hintText: r'例如：D:\downloads\demo-module.zip 或 /path/to/module.zip',
            helperText: '支持直接粘贴文件管理器复制的完整路径（自动去除首尾引号）',
            helperMaxLines: 2,
            errorText: _localPathFieldError,
            errorMaxLines: 2,
          ),
        );
    }
  }

  Widget _buildSafetyHint(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      decoration: BoxDecoration(
        color: cs.surfaceContainer,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            Icons.verified_user_outlined,
            size: 16,
            color: cs.onSurfaceVariant,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              '小果影视源仅在独立沙箱中按声明域名运行，导入前请核对预览中的访问域名与分级信息',
              style: theme.textTheme.bodySmall?.copyWith(
                color: cs.onSurfaceVariant,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildActionBar(BuildContext context, {required bool isCompact}) {
    final preview = _preview;
    final canConfirm = preview != null &&
        !_busy &&
        !(preview.bundle.manifest.adult && !widget.showNsfw);

    final parseBtn = preview == null
        ? FilledButton(
            key: const ValueKey('guoapp_parse_preview_btn'),
            onPressed: _busy ? null : () => unawaited(_handlePreparePreview()),
            child: _preparing
                ? const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      SizedBox(
                        width: 15,
                        height: 15,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                      SizedBox(width: 8),
                      Text('解析中…'),
                    ],
                  )
                : const Text('解析并预览'),
          )
        : OutlinedButton(
            key: const ValueKey('guoapp_parse_preview_btn'),
            onPressed: _busy ? null : () => unawaited(_handlePreparePreview()),
            child: _preparing
                ? const SizedBox(
                    width: 15,
                    height: 15,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Text('重新解析'),
          );

    final confirmBtn = preview == null
        ? null
        : FilledButton(
            key: const ValueKey('guoapp_import_confirm_btn'),
            onPressed: canConfirm ? () => unawaited(_handleCommitImport()) : null,
            child: _committing
                ? const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      SizedBox(
                        width: 15,
                        height: 15,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                      SizedBox(width: 8),
                      Text('导入中…'),
                    ],
                  )
                : const Text('确认导入'),
          );

    final cancelBtn = widget.onCancel == null
        ? null
        : OutlinedButton(
            key: const ValueKey('guoapp_import_cancel_btn'),
            onPressed: _handleCancel,
            child: const Text('取消'),
          );

    if (isCompact) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (confirmBtn != null) ...[
            confirmBtn,
            const SizedBox(height: 8),
          ],
          Row(
            children: [
              if (cancelBtn != null) ...[
                Expanded(child: cancelBtn),
                const SizedBox(width: 10),
              ],
              Expanded(child: parseBtn),
            ],
          ),
        ],
      );
    }

    return SizedBox(
      width: double.infinity,
      child: Wrap(
        alignment: WrapAlignment.end,
        spacing: 10,
        runSpacing: 8,
        children: [
          if (cancelBtn != null) cancelBtn,
          parseBtn,
          if (confirmBtn != null) confirmBtn,
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final mqSize = MediaQuery.sizeOf(context);

    return LayoutBuilder(
      builder: (context, constraints) {
        final effectiveWidth = constraints.hasBoundedWidth
            ? math.min(constraints.maxWidth, mqSize.width)
            : mqSize.width;
        final effectiveHeight = constraints.hasBoundedHeight
            ? math.min(constraints.maxHeight, mqSize.height)
            : mqSize.height;

        if (effectiveWidth < 260 || effectiveHeight < 120) {
          return const SizedBox.shrink();
        }

        final isCompactActions = effectiveWidth < 420;
        final content = Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _buildModeSelector(context, effectiveWidth),
            const SizedBox(height: 12),
            _buildActiveModeInputs(context),
            const SizedBox(height: 12),
            _buildSafetyHint(context),
            if (_bannerError != null) ...[
              const SizedBox(height: 12),
              Container(
                key: const ValueKey('guoapp_import_error_banner'),
                width: double.infinity,
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                decoration: BoxDecoration(
                  color: cs.errorContainer,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      Icons.error_outline_rounded,
                      size: 16,
                      color: cs.onErrorContainer,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _bannerError!,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: cs.onErrorContainer,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
            if (_preview != null) ...[
              const SizedBox(height: 12),
              GuoappModulePreviewCard(
                preview: _preview!,
                showNsfw: widget.showNsfw,
              ),
            ],
            const SizedBox(height: 16),
            _buildActionBar(context, isCompact: isCompactActions),
          ],
        );

        // When hosted directly in a bounded container (e.g. full page or sheet
        // body), provide smooth scrolling plus safe clearance for Android 48dp
        // 3-button nav bar and soft keyboards. When embedded inside an outer
        // SingleChildScrollView (e.g. AlertDialog / showCadenceFormModal),
        // render naturally without double-scrolling or double-padding.
        if (constraints.hasBoundedHeight) {
          final mq = MediaQuery.of(context);
          final safeBottom = math.max(mq.padding.bottom, mq.viewPadding.bottom);
          final keyboardExtra = math.max(0.0, mq.viewInsets.bottom - safeBottom);
          return SafeArea(
            top: false,
            maintainBottomViewPadding: true,
            child: SingleChildScrollView(
              key: const ValueKey('guoapp_import_panel'),
              padding: EdgeInsets.only(bottom: keyboardExtra),
              child: content,
            ),
          );
        }

        return KeyedSubtree(
          key: const ValueKey('guoapp_import_panel'),
          child: content,
        );
      },
    );
  }
}

/// Opens a responsive Material 3 modal (centered dialog on desktop/tablet,
/// safe scrollable bottom sheet on mobile portrait & landscape) hosting
/// [GuoappImportPanel].
Future<PluginManifest?> showGuoappImportSheet(
  BuildContext context, {
  required bool showNsfw,
  Listenable? showNsfwListenable,
  bool Function()? showNsfwGetter,
  bool enableLocalPathMode = true,
  required GuoappPrepareZipUrlCallback onPrepareZipUrl,
  required GuoappPreparePasteCallback onPreparePaste,
  GuoappPrepareLocalPathCallback? onPrepareLocalPath,
  required GuoappCommitImportCallback onCommitImport,
}) {
  return showCadenceFormModal<PluginManifest>(
    context: context,
    builder: (modalCtx) {
      final isWide = isCadenceDialogViewport(modalCtx);
      Widget buildPanel(bool effectiveShowNsfw) => GuoappImportPanel(
            showNsfw: effectiveShowNsfw,
            enableLocalPathMode: enableLocalPathMode,
            onPrepareZipUrl: onPrepareZipUrl,
            onPreparePaste: onPreparePaste,
            onPrepareLocalPath: onPrepareLocalPath,
            onCommitImport: onCommitImport,
            onImported: (manifest) {
              if (modalCtx.mounted) {
                Navigator.of(modalCtx).pop(manifest);
              }
            },
            onCancel: () {
              if (modalCtx.mounted) {
                Navigator.of(modalCtx).pop();
              }
            },
          );

      final panel = (showNsfwListenable != null && showNsfwGetter != null)
          ? ListenableBuilder(
              listenable: showNsfwListenable,
              builder: (_, __) => buildPanel(showNsfwGetter()),
            )
          : buildPanel(showNsfw);

      if (!isWide) {
        return SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '导入小果影视源',
                style: Theme.of(modalCtx).textTheme.titleLarge,
              ),
              const SizedBox(height: 14),
              panel,
            ],
          ),
        );
      }

      return AlertDialog(
        title: const Text('导入小果影视源'),
        content: SizedBox(
          width: 480,
          child: SingleChildScrollView(child: panel),
        ),
      );
    },
  );
}
