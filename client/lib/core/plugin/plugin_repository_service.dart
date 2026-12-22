import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../protocol/ws_models.dart';
import 'js_plugin_runtime.dart';
import 'plugin_models.dart';

typedef _Entry = ({PluginManifest manifest, Uri script});

String _cacheKey(_Entry entry) {
  final plugin = entry.manifest;
  final identity = [
    plugin.repoUrl,
    plugin.id,
    plugin.version,
    entry.script.toString()
  ];
  return 'plugin.script:${jsonEncode(identity)}';
}

bool _isNewer(String latest, String current) {
  final numericVersion = RegExp(r'^\d+(?:\.\d+)*$');
  if (!numericVersion.hasMatch(latest) || !numericVersion.hasMatch(current)) {
    return false;
  }
  final next = latest.split('.');
  final previous = current.split('.');
  for (var i = 0; i < next.length || i < previous.length; i++) {
    final a = i < next.length ? int.tryParse(next[i]) : 0;
    final b = i < previous.length ? int.tryParse(previous[i]) : 0;
    if (a == null || b == null) return false;
    if (a != b) return a > b;
  }
  return false;
}

class RepositoryNotSubscribedError extends StateError {
  RepositoryNotSubscribedError() : super('Repository not subscribed');
}

class PluginDisabledError extends StateError {
  PluginDisabledError(String id) : super('插件「$id」已禁用，请先在插件中心启用');
}

class PluginRepositoryService {
  static const _indexPrefix = 'plugin.index:';
  static const _localPrefix = 'plugin.local:';
  static Future<void> _pendingIndexWrite = Future.value();
  final Dio _dio;
  final SharedPreferencesAsync _storage;
  final bool _ownsDio;

  PluginRepositoryService({Dio? dio, SharedPreferencesAsync? storage})
      : _dio = dio ??
            Dio(BaseOptions(
              connectTimeout: const Duration(seconds: 10),
              receiveTimeout: const Duration(seconds: 15),
            )),
        _ownsDio = dio == null,
        _storage = storage ?? SharedPreferencesAsync();

  Future<String> _fetch(Uri url) async {
    final response = await _dio
        .getUri<String>(url,
            options: Options(
              responseType: ResponseType.plain,
              followRedirects: false,
            ))
        .timeout(const Duration(seconds: 30));
    if (response.statusCode != 200 || response.data == null) {
      throw StateError('Plugin repository HTTP ${response.statusCode}');
    }
    return response.data!;
  }

  Map<String, _Entry> _parse(Uri repo, String index) {
    final data = jsonDecode(index);
    if (data is! Map || data['plugins'] is! List) {
      throw const FormatException('Invalid plugin index');
    }
    final entries = <String, _Entry>{};
    for (final item in data['plugins']) {
      if (item is! Map<String, dynamic> || item['script_url'] is! String) {
        throw const FormatException('Invalid plugin entry');
      }
      final manifest = PluginManifest.video(item, repoUrl: repo.toString());
      final path = item['script_url'] as String;
      final script = repo.resolve(path);
      if (path.trim().isEmpty ||
          script.scheme != 'https' ||
          script.host.isEmpty ||
          script.origin != repo.origin ||
          script.userInfo.isNotEmpty ||
          script.hasFragment) {
        throw const FormatException('Invalid script URL');
      }
      if (entries.containsKey(manifest.id)) {
        throw const FormatException('Duplicate plugin ID');
      }
      entries[manifest.id] = (manifest: manifest, script: script);
    }
    return entries;
  }

  // Keep read-modify-write operations on the same snapshot in order.
  Future<void> _writeIndex(
      Uri repo, FutureOr<String> Function(String key) build) async {
    final previous = _pendingIndexWrite;
    final done = Completer<void>();
    _pendingIndexWrite = done.future;
    await previous;
    try {
      final key = '$_indexPrefix$repo';
      await _storage.setString(key, await build(key));
    } finally {
      done.complete();
    }
  }

  /// Only an explicit subscription can authorize a repository for LOAD_MEDIA.
  Future<List<PluginManifest>> subscribe(String repoUrl) async {
    final repo = pluginHttpUri(repoUrl);
    if (repo.scheme != 'https' || repo.hasFragment) {
      throw const FormatException('Expected HTTPS repository index');
    }
    final index = await _fetch(repo);
    final entries = _parse(repo, index);
    await _writeIndex(repo, (_) => index);
    return entries.values.map((entry) => entry.manifest).toList();
  }

  Future<void> setPluginEnabled(String pluginId, bool enabled) =>
      _storage.setString('plugin.enabled:$pluginId', enabled.toString());

  Future<bool> isPluginEnabled(String pluginId) async =>
      await _storage.getString('plugin.enabled:$pluginId') != 'false';

  Future<PluginManifest> importLocalPlugin({
    required String id,
    required String name,
    required String version,
    required String sourceCode,
  }) async {
    if (!RegExp(r'^[a-zA-Z0-9_-]+(?:\.[a-zA-Z0-9_-]+)*$').hasMatch(id)) {
      throw const FormatException('Invalid plugin ID');
    }
    logicalEpisodeId(id);
    if (sourceCode.trim().isEmpty) throw const FormatException('Empty script');
    final manifest = PluginManifest.video({
      'id': id,
      'name': name,
      'version': version,
      'type': 'video',
    }, repoUrl: PluginManifest.localRepoUrl);
    final code =
        '$sourceCode\nglobalThis.manifest ??= ${jsonEncode(manifest.toJson())};';
    final runtime = await _load(manifest, code);
    runtime.dispose();
    await _storage.setString(
        '$_localPrefix$id',
        jsonEncode({
          ...manifest.toJson(),
          'source': code,
        }));
    return manifest;
  }

  /// Includes subscribed entries before their first download.
  Future<List<PluginManifest>> listPlugins() async {
    final plugins = <PluginManifest>[];
    final keys = (await _storage.getKeys()).toList()..sort();
    for (final key in keys) {
      if (key.startsWith(_indexPrefix)) {
        final repo = pluginHttpUri(key.substring(_indexPrefix.length));
        final entries = _parse(repo, (await _storage.getString(key))!);
        plugins.addAll(entries.values.map((entry) => entry.manifest));
      } else if (key.startsWith(_localPrefix)) {
        final data = jsonDecode((await _storage.getString(key))!);
        plugins.add(
            PluginManifest.video(data, repoUrl: PluginManifest.localRepoUrl));
      }
    }
    return plugins;
  }

  /// The caller owns the returned runtime and must dispose it.
  Future<JsPluginRuntime> ensureInstalled(
      {required String repoUrl, required String pluginId}) async {
    if (!await isPluginEnabled(pluginId)) {
      throw PluginDisabledError(pluginId);
    }
    if (repoUrl == PluginManifest.localRepoUrl) {
      final raw = await _storage.getString('$_localPrefix$pluginId');
      if (raw == null) throw StateError('请先在本机导入插件「$pluginId」');
      final data = jsonDecode(raw);
      return _load(
          PluginManifest.video(data, repoUrl: repoUrl), data['source']);
    }
    final repo = pluginHttpUri(repoUrl);
    final index = await _storage.getString('$_indexPrefix$repo');
    if (index == null) throw RepositoryNotSubscribedError();
    final entry = _parse(repo, index)[pluginId];
    if (entry == null) throw StateError('Plugin not in subscribed index');
    return _install(entry);
  }

  Future<JsPluginRuntime> _install(_Entry entry) async {
    final key = _cacheKey(entry);
    final cached = await _storage.getString(key);
    final code = cached ?? await _fetch(entry.script);
    return _load(entry.manifest, code, cacheKey: cached == null ? key : null);
  }

  Future<JsPluginRuntime> _load(PluginManifest expected, String code,
      {String? cacheKey}) async {
    final runtime = JsPluginRuntime(dio: _dio, storage: _storage);
    var installed = false;
    try {
      final actual =
          await runtime.loadPluginScript(code, repoUrl: expected.repoUrl);
      if (actual.id != expected.id ||
          actual.version != expected.version ||
          actual.name != expected.name) {
        throw const FormatException('Plugin manifest differs from index');
      }
      if (cacheKey != null) await _storage.setString(cacheKey, code);
      installed = true;
      return runtime;
    } finally {
      if (!installed) runtime.dispose();
    }
  }

  Future<List<PluginUpdateInfo>> checkForUpdates() async {
    final keys = await _storage.getKeys();
    final updates = <PluginUpdateInfo>[];
    for (final key in keys.where((key) => key.startsWith(_indexPrefix))) {
      final repo = pluginHttpUri(key.substring(_indexPrefix.length));
      final entries = _parse(repo, (await _storage.getString(key))!);
      final installed =
          entries.values.where((e) => keys.contains(_cacheKey(e)));
      if (installed.isEmpty) continue;
      final latest = _parse(repo, await _fetch(repo));
      for (final entry in installed) {
        final current = entry.manifest;
        final next = latest[current.id]?.manifest;
        if (next != null && _isNewer(next.version, current.version)) {
          updates.add(PluginUpdateInfo(current: current, latest: next));
        }
      }
    }
    return updates;
  }

  Future<PluginManifest> updatePlugin(String pluginId,
      {String? repoUrl}) async {
    final matches = (await listPlugins()).where((plugin) =>
        !plugin.isLocalCustom &&
        plugin.id == pluginId &&
        (repoUrl == null || plugin.repoUrl == repoUrl));
    if (matches.isEmpty) throw StateError('Plugin not in subscribed index');
    if (matches.length > 1) throw StateError('多个仓库包含该插件，请指定仓库地址');
    final current = matches.single;
    final repo = pluginHttpUri(current.repoUrl);
    final latest = _parse(repo, await _fetch(repo))[pluginId];
    if (latest == null) throw StateError('Plugin not in latest index');
    if (!_isNewer(latest.manifest.version, current.version)) return current;
    final runtime = await _install(latest);
    runtime.dispose();

    // Publish just the verified entry, leaving other plugins pinned.
    await _writeIndex(repo, (key) async {
      final index = jsonDecode((await _storage.getString(key))!);
      final item =
          (index['plugins'] as List).singleWhere((p) => p['id'] == pluginId);
      if (item['version'] != current.version) {
        throw StateError('Plugin changed during update');
      }
      item['name'] = latest.manifest.name;
      item['version'] = latest.manifest.version;
      item['script_url'] = latest.script.toString();
      return jsonEncode(index);
    });
    return latest.manifest;
  }

  Future<PluginSearchResult> searchAcrossEnabledPlugins(String keyword) async {
    final plugins = await listPlugins();
    final results = await Future.wait(plugins.map((plugin) async {
      PluginSearchResult failure(Object error) => PluginSearchResult(
          items: const [],
          failures: [PluginSearchFailure(plugin: plugin, error: error)]);
      try {
        final runtime =
            await ensureInstalled(repoUrl: plugin.repoUrl, pluginId: plugin.id);
        try {
          final items = await runtime.search(keyword);
          return PluginSearchResult(
              items: [for (final item in items) (plugin: plugin, item: item)],
              failures: const []);
        } finally {
          runtime.dispose();
        }
      } on PluginDisabledError {
        return const PluginSearchResult(items: [], failures: []);
      } on StateError catch (error) {
        return failure(error);
      } on Exception catch (error) {
        return failure(error);
      }
    }));
    return PluginSearchResult(
      items: results.expand((result) => result.items).toList(),
      failures: results.expand((result) => result.failures).toList(),
    );
  }

  Future<PlayStreamSource> resolve(SharedMediaDescriptor media) async {
    if (!media.hasLogicalIds) {
      throw const FormatException('Expected logical media identifiers');
    }
    logicalEpisodeId(media.epId);
    final runtime =
        await ensureInstalled(repoUrl: media.repoUrl, pluginId: media.pluginId);
    try {
      return await runtime.getPlayUrl(media.epId);
    } finally {
      runtime.dispose();
    }
  }

  void dispose() {
    if (_ownsDio) _dio.close(force: true);
  }
}
