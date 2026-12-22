import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/plugin/plugin_models.dart';
import '../../core/plugin/plugin_repository_service.dart';
import '../../core/protocol/ws_models.dart';
import '../home/widgets/solo_hero_section.dart';

/// Persisted record of a user-subscribed HTTPS plugin repository.
@immutable
class SubscribedRepoRecord {
  final String repoUrl;
  final List<PluginManifest> plugins;
  final int subscribedAtMs;

  const SubscribedRepoRecord({
    required this.repoUrl,
    required this.plugins,
    required this.subscribedAtMs,
  });

  factory SubscribedRepoRecord.fromJson(Map<String, dynamic> json) {
    final repoUrl = json['repo_url'] as String? ?? '';
    final rawPlugins = (json['plugins'] as List?) ?? const [];
    return SubscribedRepoRecord(
      repoUrl: repoUrl,
      plugins: rawPlugins
          .whereType<Map>()
          .map(
            (e) => PluginManifest.fromJson(
              Map<String, dynamic>.from(e),
              repoUrl: repoUrl,
            ),
          )
          .toList(),
      subscribedAtMs: (json['subscribed_at_ms'] as num?)?.toInt() ?? 0,
    );
  }

  Map<String, dynamic> toJson() => {
        'repo_url': repoUrl,
        'plugins': plugins.map((p) => p.toJson()).toList(),
        'subscribed_at_ms': subscribedAtMs,
      };
}

/// Aggregated search hit associating a [MediaSearchItem] with its source plugin.
@immutable
class PluginSearchHit {
  final PluginManifest plugin;
  final MediaSearchItem item;

  const PluginSearchHit({
    required this.plugin,
    required this.item,
  });
}

enum MediaResolvePhase {
  idle,
  verifyingPlugin,
  installingPlugin,
  resolvingStream,
  error,
}

/// Real-time resolution state exposed to `WatchPage` for missing-plugin
/// alignment progress and parse-failure retry overlays.
@immutable
class MediaResolveState {
  final MediaResolvePhase phase;
  final SharedMediaDescriptor? descriptor;
  final String? message;
  final bool isMissingPluginAlignment;

  const MediaResolveState({
    this.phase = MediaResolvePhase.idle,
    this.descriptor,
    this.message,
    this.isMissingPluginAlignment = false,
  });

  static const idle = MediaResolveState();

  bool get isLoading =>
      phase == MediaResolvePhase.verifyingPlugin ||
      phase == MediaResolvePhase.installingPlugin ||
      phase == MediaResolvePhase.resolvingStream;

  bool get hasError => phase == MediaResolvePhase.error;

  int get stepIndex => switch (phase) {
        MediaResolvePhase.verifyingPlugin => 0,
        MediaResolvePhase.installingPlugin => 1,
        MediaResolvePhase.resolvingStream => 2,
        _ => 0,
      };
}

/// User-facing validation or network error raised by plugin hub operations.
class PluginHubException implements Exception {
  final String message;

  const PluginHubException(this.message);

  @override
  String toString() => message;
}

/// Feature-layer coordinator bridging `PluginRepositoryService`, built-in
/// offline demo catalog, UI search/detail panels, and `LocalPlayerController`.
class PluginHubController extends ChangeNotifier {
  static const String _reposStorageKey = 'cadence_subscribed_plugin_repos_v1';

  static const PluginManifest builtInDemoManifest = PluginManifest(
    id: 'mock_vod_demo',
    name: '公开测试流演示源',
    version: '1.1.0',
    type: 'video',
    repoUrl: '',
  );

  PluginRepositoryService? _repositoryService;
  bool _ownsRepositoryService = false;
  final ValueNotifier<MediaResolveState> resolveState =
      ValueNotifier<MediaResolveState>(MediaResolveState.idle);

  List<SubscribedRepoRecord> _repositories = const [];
  final Set<String> _verifiedRemotePlugins = <String>{};
  bool _loaded = false;

  PluginHubController({
    PluginRepositoryService? repositoryService,
  }) : _repositoryService = repositoryService;

  PluginRepositoryService get repositoryService {
    final existing = _repositoryService;
    if (existing != null) return existing;
    final created = PluginRepositoryService();
    _repositoryService = created;
    _ownsRepositoryService = true;
    return created;
  }

  List<SubscribedRepoRecord> get repositories => List.unmodifiable(_repositories);

  bool get isLoaded => _loaded;

  /// All available video plugins: built-in offline demo first, then subscribed.
  List<PluginManifest> get allPlugins => [
        builtInDemoManifest,
        for (final repo in _repositories) ...repo.plugins,
      ];

  bool isPluginInstalled(PluginManifest manifest) {
    if (manifest.repoUrl.isEmpty && manifest.id == builtInDemoManifest.id) {
      return true;
    }
    return _verifiedRemotePlugins.contains(_pluginKey(manifest.repoUrl, manifest.id));
  }

  static String _pluginKey(String repoUrl, String pluginId) =>
      '$repoUrl::$pluginId';

  Future<void> loadSavedRepositories() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_reposStorageKey);
    if (raw == null || raw.isEmpty) {
      _repositories = const [];
      _loaded = true;
      notifyListeners();
      return;
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        _repositories = decoded
            .whereType<Map>()
            .map((e) => SubscribedRepoRecord.fromJson(Map<String, dynamic>.from(e)))
            .where((r) => r.repoUrl.isNotEmpty)
            .toList();
      }
    } on FormatException {
      _repositories = const [];
    } on TypeError {
      _repositories = const [];
    }
    _loaded = true;
    notifyListeners();
  }

  Future<void> _persistRepositories() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _reposStorageKey,
      jsonEncode(_repositories.map((r) => r.toJson()).toList()),
    );
  }

  /// Validates and subscribes an HTTPS repository `index.json` via
  /// `PluginRepositoryService.subscribe`.
  Future<List<PluginManifest>> subscribeRepository(String rawUrl) async {
    final trimmed = rawUrl.trim();
    if (trimmed.isEmpty) {
      throw const PluginHubException('请输入 HTTPS 插件仓库 index.json 地址');
    }
    final parsed = Uri.tryParse(trimmed);
    if (parsed == null || parsed.host.isEmpty) {
      throw const PluginHubException('仓库地址格式无效，请输入完整的 HTTPS 链接');
    }
    if (parsed.scheme != 'https') {
      throw const PluginHubException('仅支持 HTTPS 插件仓库地址（安全校验未通过）');
    }
    if (parsed.hasFragment || parsed.userInfo.isNotEmpty) {
      throw const PluginHubException('仓库地址不得包含凭证或 # 片段');
    }

    try {
      final manifests = await repositoryService.subscribe(trimmed);
      final normalizedUrl = parsed.toString();
      final record = SubscribedRepoRecord(
        repoUrl: normalizedUrl,
        plugins: manifests,
        subscribedAtMs: DateTime.now().millisecondsSinceEpoch,
      );
      _repositories = [
        record,
        ..._repositories.where((r) => r.repoUrl != normalizedUrl),
      ];
      await _persistRepositories();
      notifyListeners();
      return manifests;
    } catch (e) {
      throw PluginHubException(formatPluginError(e));
    }
  }

  Future<void> removeRepository(String repoUrl) async {
    _repositories = _repositories.where((r) => r.repoUrl != repoUrl).toList();
    _verifiedRemotePlugins.removeWhere((k) => k.startsWith('$repoUrl::'));
    await _persistRepositories();
    notifyListeners();
  }

  /// Searches across the selected plugin (or built-in demo when null).
  Future<List<PluginSearchHit>> search(
    String keyword, {
    PluginManifest? plugin,
  }) async {
    final target = plugin ?? builtInDemoManifest;
    final trimmed = keyword.trim();

    if (target.repoUrl.isEmpty && target.id == builtInDemoManifest.id) {
      final items = LocalCatalogItem.searchBuiltIn(trimmed);
      return items
          .map((item) => PluginSearchHit(plugin: builtInDemoManifest, item: item))
          .toList();
    }

    try {
      final runtime = await repositoryService.ensureInstalled(
        repoUrl: target.repoUrl,
        pluginId: target.id,
      );
      try {
        _verifiedRemotePlugins.add(_pluginKey(target.repoUrl, target.id));
        final items = await runtime.search(trimmed);
        notifyListeners();
        return items
            .map((item) => PluginSearchHit(plugin: target, item: item))
            .toList();
      } finally {
        runtime.dispose();
      }
    } catch (e) {
      throw PluginHubException(formatPluginError(e));
    }
  }

  /// Loads media detail (description, play lines, episodes) for a search hit.
  Future<MediaDetail> getDetail(PluginManifest plugin, String mediaId) async {
    if (plugin.repoUrl.isEmpty && plugin.id == builtInDemoManifest.id) {
      final detail = LocalCatalogItem.detailForBuiltIn(mediaId);
      if (detail == null) {
        throw const PluginHubException('未在内置演示源中找到该剧目');
      }
      return detail;
    }

    try {
      final runtime = await repositoryService.ensureInstalled(
        repoUrl: plugin.repoUrl,
        pluginId: plugin.id,
      );
      try {
        _verifiedRemotePlugins.add(_pluginKey(plugin.repoUrl, plugin.id));
        final detail = await runtime.getDetail(mediaId);
        notifyListeners();
        return detail;
      } finally {
        runtime.dispose();
      }
    } catch (e) {
      throw PluginHubException(formatPluginError(e));
    }
  }

  /// Stream resolver wired directly into `LocalPlayerController.resolveStream`.
  /// Supports built-in offline demo catalog and subscribed QuickJS plugins,
  /// updating [resolveState] so `WatchPage` can display alignment & retry UI.
  Future<PlayStreamSource> resolveStream(SharedMediaDescriptor descriptor) async {
    final effectiveRepo = _resolveRepoUrlFor(descriptor);

    // Built-in offline demo source (zero server / zero subscription required)
    if (effectiveRepo.isEmpty && descriptor.pluginId == builtInDemoManifest.id) {
      resolveState.value = MediaResolveState(
        phase: MediaResolvePhase.resolvingStream,
        descriptor: descriptor,
        message: '正在解析内置演示源片源…',
      );
      final source = LocalCatalogItem.resolveBuiltInStream(descriptor.epId);
      if (source == null) {
        const msg = '内置演示源中未找到对应剧集，请重新选集或重试';
        resolveState.value = MediaResolveState(
          phase: MediaResolvePhase.error,
          descriptor: descriptor,
          message: msg,
        );
        throw StateError(msg);
      }
      resolveState.value = MediaResolveState.idle;
      return source;
    }

    if (effectiveRepo.isEmpty) {
      final msg = '插件「${descriptor.pluginId}」尚未订阅仓库源，请先在插件中心订阅 HTTPS 仓库';
      resolveState.value = MediaResolveState(
        phase: MediaResolvePhase.error,
        descriptor: descriptor,
        message: msg,
      );
      throw StateError(msg);
    }

    final key = _pluginKey(effectiveRepo, descriptor.pluginId);
    final needsAlign = !_verifiedRemotePlugins.contains(key);

    resolveState.value = MediaResolveState(
      phase: MediaResolvePhase.verifyingPlugin,
      descriptor: descriptor,
      message: '正在校验插件源 ${descriptor.pluginId}…',
      isMissingPluginAlignment: needsAlign,
    );

    try {
      if (needsAlign) {
        resolveState.value = MediaResolveState(
          phase: MediaResolvePhase.installingPlugin,
          descriptor: descriptor,
          message: '检测到本地缺少插件，正在从已订阅仓库自动拉取安装…',
          isMissingPluginAlignment: true,
        );
      }

      final targetDescriptor = descriptor.repoUrl.isEmpty
          ? SharedMediaDescriptor(
              pluginId: descriptor.pluginId,
              repoUrl: effectiveRepo,
              mediaId: descriptor.mediaId,
              lineIndex: descriptor.lineIndex,
              epId: descriptor.epId,
              title: descriptor.title,
              episodeTitle: descriptor.episodeTitle,
              startPositionMs: descriptor.startPositionMs,
            )
          : descriptor;

      resolveState.value = MediaResolveState(
        phase: MediaResolvePhase.resolvingStream,
        descriptor: targetDescriptor,
        message: '正在由本地 QuickJS 沙箱解析播放地址…',
        isMissingPluginAlignment: needsAlign,
      );

      final source = await repositoryService.resolve(targetDescriptor);
      _verifiedRemotePlugins.add(key);
      resolveState.value = MediaResolveState.idle;
      notifyListeners();
      return source;
    } catch (e) {
      final friendly = formatPluginError(e);
      resolveState.value = MediaResolveState(
        phase: MediaResolvePhase.error,
        descriptor: descriptor,
        message: friendly,
        isMissingPluginAlignment: needsAlign,
      );
      rethrow;
    }
  }

  void clearResolveState() {
    if (resolveState.value.phase != MediaResolvePhase.idle) {
      resolveState.value = MediaResolveState.idle;
    }
  }

  String _resolveRepoUrlFor(SharedMediaDescriptor descriptor) {
    if (descriptor.repoUrl.trim().isNotEmpty) {
      return descriptor.repoUrl.trim();
    }
    if (descriptor.pluginId == builtInDemoManifest.id) return '';
    for (final repo in _repositories) {
      if (repo.plugins.any((p) => p.id == descriptor.pluginId)) {
        return repo.repoUrl;
      }
    }
    return '';
  }

  static String formatPluginError(Object error) {
    if (error is PluginHubException) return error.message;
    if (error is FormatException) {
      final msg = error.message;
      if (msg.contains('HTTPS')) {
        return '仅支持 HTTPS 插件仓库地址（安全校验未通过）';
      }
      if (msg.contains('Invalid script URL')) {
        return '插件脚本地址必须与仓库同源且使用 HTTPS';
      }
      if (msg.contains('Duplicate plugin ID')) {
        return '仓库索引中存在重复的插件 ID，已拒绝导入';
      }
      if (msg.contains('manifest differs')) {
        return '插件脚本声明与仓库索引不一致，已中止安装';
      }
      return '仓库索引或插件格式校验失败：$msg';
    }
    if (error is DioException) {
      final code = error.response?.statusCode;
      if (code != null) {
        return '请求插件仓库失败（HTTP $code），请检查地址是否可访问';
      }
      return '网络请求失败，请检查网络连接或仓库地址是否正确';
    }
    if (error is StateError) {
      final msg = error.message;
      if (msg.contains('Repository not subscribed')) {
        return '该插件所属仓库尚未订阅，请先在插件中心订阅仓库源';
      }
      if (msg.contains('Plugin not in subscribed index')) {
        return '已订阅仓库中不包含该插件，请刷新仓库索引后重试';
      }
      return msg;
    }
    return '插件操作失败：$error';
  }

  @override
  void dispose() {
    if (_ownsRepositoryService) {
      _repositoryService?.dispose();
    }
    resolveState.dispose();
    super.dispose();
  }
}
