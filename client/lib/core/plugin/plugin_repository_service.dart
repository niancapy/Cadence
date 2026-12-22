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

class ObsoletePluginUpdateError extends StateError {
  ObsoletePluginUpdateError(super.message);
}

class PluginRepositoryService {
  static const _indexPrefix = 'plugin.index:';
  static const _localPrefix = 'plugin.local:';
  static Completer<void>? _pendingChange;
  static int _nextGeneration = 0;
  static final _pendingSubscriptions = <Uri, int>{};
  bool _subscriptionsBlocked = false;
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

  // Serialize trust changes and activation, never network requests.
  Future<T> _serialized<T>(Future<T> Function() operation) async {
    final previous = _pendingChange;
    final done = _pendingChange = Completer<void>();
    if (previous != null) await previous.future;
    try {
      return await operation();
    } finally {
      if (_pendingChange == done) _pendingChange = null;
      done.complete();
    }
  }

  /// Only an explicit subscription can authorize a repository for LOAD_MEDIA.
  Future<List<PluginManifest>> subscribe(String repoUrl) async {
    final repo = pluginHttpUri(repoUrl);
    if (repo.scheme != 'https' || repo.hasFragment) {
      throw const FormatException('Expected HTTPS repository index');
    }
    if (_subscriptionsBlocked) throw RepositoryNotSubscribedError();
    final generation = _pendingSubscriptions[repo] = ++_nextGeneration;
    try {
      final index = await _fetch(repo);
      final entries = _parse(repo, index);
      await _serialized(() async {
        if (_subscriptionsBlocked ||
            _pendingSubscriptions[repo] != generation) {
          throw RepositoryNotSubscribedError();
        }
        await _storage.setString('$_indexPrefix$repo', index);
      });
      if (_pendingSubscriptions[repo] != generation) {
        throw RepositoryNotSubscribedError();
      }
      return entries.values.map((entry) => entry.manifest).toList();
    } finally {
      if (_pendingSubscriptions[repo] == generation) {
        _pendingSubscriptions.remove(repo);
      }
    }
  }

  Future<void> unsubscribe(String repoUrl) async {
    final repo = pluginHttpUri(repoUrl);
    _pendingSubscriptions.remove(repo);
    await _serialized(() async {
      await _storage.remove('$_indexPrefix$repo');
      final prefix = 'plugin.script:[${jsonEncode(repo.toString())},';
      for (final key in await _storage.getKeys()) {
        if (key.startsWith(prefix)) await _storage.remove(key);
      }
    });
  }

  // Keep the damaged catalog intact until the user explicitly resets it.
  void quarantineSubscriptions() {
    _subscriptionsBlocked = true;
  }

  Future<void> resetSubscriptions() async {
    for (final key in await _storage.getKeys()) {
      if (key.startsWith(_indexPrefix)) {
        await unsubscribe(key.substring(_indexPrefix.length));
      }
    }
    _subscriptionsBlocked = false;
  }

  Future<void> removeLocalPlugin(String pluginId) =>
      _serialized(() => _storage.remove('$_localPrefix$pluginId'));

  Future<void> setPluginEnabled(String pluginId, bool enabled) => _serialized(
      () => _storage.setString('plugin.enabled:$pluginId', enabled.toString()));

  Future<bool> isPluginEnabled(String pluginId) async =>
      await _storage.getString('plugin.enabled:$pluginId') != 'false';

  Future<void> _requireEnabled(String pluginId) async {
    if (!await isPluginEnabled(pluginId)) throw PluginDisabledError(pluginId);
  }

  Future<String> _subscribedIndex(Uri repo) async {
    if (_subscriptionsBlocked) throw RepositoryNotSubscribedError();
    final index = await _storage.getString('$_indexPrefix$repo');
    if (index == null) throw RepositoryNotSubscribedError();
    return index;
  }

  PluginManifest _localManifest(String id, Map<String, dynamic> data) {
    if (data['id'] != id) {
      throw const FormatException('Local plugin ID mismatch');
    }
    return PluginManifest.video(data, repoUrl: PluginManifest.localRepoUrl);
  }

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
    await _serialized(() => _storage.setString(
        '$_localPrefix$id',
        jsonEncode({
          ...manifest.toJson(),
          'source': code,
        })));
    return manifest;
  }

  /// Includes subscribed entries before their first download.
  Future<List<PluginManifest>> listPlugins() async {
    final plugins = <PluginManifest>[];
    final keys = (await _storage.getKeys()).toList()..sort();
    for (final key in keys) {
      if (!_subscriptionsBlocked && key.startsWith(_indexPrefix)) {
        final repo = pluginHttpUri(key.substring(_indexPrefix.length));
        final index = await _storage.getString(key);
        if (index == null) continue;
        final entries = _parse(repo, index);
        plugins.addAll(entries.values.map((entry) => entry.manifest));
      } else if (key.startsWith(_localPrefix)) {
        final raw = await _storage.getString(key);
        if (raw == null) continue;
        plugins.add(_localManifest(
            key.substring(_localPrefix.length), jsonDecode(raw)));
      }
    }
    return plugins;
  }

  Future<Map<String, dynamic>> _localRegistration(String pluginId) async {
    final raw = await _storage.getString('$_localPrefix$pluginId');
    if (raw == null) throw StateError('请先在本机导入插件「$pluginId」');
    return jsonDecode(raw) as Map<String, dynamic>;
  }

  _Entry _subscribedPlugin(Uri repo, String index, String pluginId) {
    final entry = _parse(repo, index)[pluginId];
    if (entry == null) throw StateError('Plugin not in subscribed index');
    return entry;
  }

  /// Reusing an open player needs fresh authorization but no script execution.
  Future<void> checkPlaybackAuthorization(SharedMediaDescriptor media) =>
      _serialized(() async {
        await _requireEnabled(media.pluginId);
        if (media.repoUrl == PluginManifest.localRepoUrl) {
          _localManifest(
              media.pluginId, await _localRegistration(media.pluginId));
        } else {
          final repo = pluginHttpUri(media.repoUrl);
          _subscribedPlugin(repo, await _subscribedIndex(repo), media.pluginId);
        }
      });

  /// The caller owns the returned runtime and must dispose it.
  Future<JsPluginRuntime> ensureInstalled(
      {required String repoUrl, required String pluginId}) async {
    if (repoUrl == PluginManifest.localRepoUrl) {
      return _serialized(() async {
        await _requireEnabled(pluginId);
        final data = await _localRegistration(pluginId);
        return _load(_localManifest(pluginId, data), data['source']);
      });
    }
    await _requireEnabled(pluginId);
    final repo = pluginHttpUri(repoUrl);
    final index = await _subscribedIndex(repo);
    final entry = _subscribedPlugin(repo, index, pluginId);
    final key = _cacheKey(entry);
    final cached = await _storage.getString(key);
    final code = cached ?? await _fetch(entry.script);
    return _serialized(() async {
      await _requireEnabled(pluginId);
      final active = await _subscribedIndex(repo);
      if (active != index) {
        final current = _parse(repo, active)[pluginId];
        if (current == null ||
            _cacheKey(current) != key ||
            current.manifest.name != entry.manifest.name) {
          throw StateError('Plugin changed during install');
        }
      }
      return _load(entry.manifest, code, cacheKey: cached == null ? key : null);
    });
  }

  Future<JsPluginRuntime> _load(PluginManifest expected, String code,
      {String? cacheKey}) async {
    final runtime = JsPluginRuntime(dio: _dio, storage: _storage);
    var installed = false;
    try {
      await runtime.loadPluginScript(code, registration: expected);
      if (cacheKey != null) await _storage.setString(cacheKey, code);
      installed = true;
      return runtime;
    } finally {
      if (!installed) runtime.dispose();
    }
  }

  Future<List<PluginUpdateInfo>> checkForUpdates() async {
    if (_subscriptionsBlocked) throw RepositoryNotSubscribedError();
    final keys = await _storage.getKeys();
    final updates = <PluginUpdateInfo>[];
    for (final key in keys.where((key) => key.startsWith(_indexPrefix))) {
      final repo = pluginHttpUri(key.substring(_indexPrefix.length));
      final index = await _storage.getString(key);
      if (index == null) continue;
      final entries = _parse(repo, index);
      final installed = <_Entry>[
        for (final entry in entries.values)
          if (keys.contains(_cacheKey(entry)) &&
              await isPluginEnabled(entry.manifest.id))
            entry,
      ];
      if (installed.isEmpty) continue;
      final latest = _parse(repo, await _fetch(repo));
      for (final entry in installed) {
        final current = entry.manifest;
        final next = latest[current.id]?.manifest;
        if (next != null &&
            _isNewer(next.version, current.version) &&
            await isPluginEnabled(current.id)) {
          updates.add(PluginUpdateInfo(current: current, latest: next));
        }
      }
    }
    return updates;
  }

  Future<PluginManifest> updatePlugin(String pluginId,
      {String? repoUrl}) async {
    await _requireEnabled(pluginId);
    final matches = (await listPlugins()).where((plugin) =>
        !plugin.isLocalCustom &&
        plugin.id == pluginId &&
        (repoUrl == null || plugin.repoUrl == repoUrl));
    if (matches.isEmpty) {
      throw ObsoletePluginUpdateError('Plugin not in subscribed index');
    }
    if (matches.length > 1) throw StateError('多个仓库包含该插件，请指定仓库地址');
    final current = matches.single;
    final repo = pluginHttpUri(current.repoUrl);
    final latest = _parse(repo, await _fetch(repo))[pluginId];
    if (latest == null) {
      throw ObsoletePluginUpdateError('远端索引已移除该插件，请重新检查更新');
    }
    if (!_isNewer(latest.manifest.version, current.version)) {
      throw ObsoletePluginUpdateError(
          '远端版本 ${latest.manifest.version} 不高于已安装版本 ${current.version}，请重新检查更新');
    }
    final code = await _fetch(latest.script);

    // Publish just the verified entry, leaving other plugins pinned.
    await _serialized(() async {
      await _requireEnabled(pluginId);
      final index = jsonDecode(await _subscribedIndex(repo));
      final item = (index['plugins'] as List)
          .singleWhere((p) => p['id'] == pluginId, orElse: () => null);
      if (item == null || item['version'] != current.version) {
        throw ObsoletePluginUpdateError('升级期间插件已变更，请重新检查更新');
      }
      final runtime =
          await _load(latest.manifest, code, cacheKey: _cacheKey(latest));
      runtime.dispose();
      item['name'] = latest.manifest.name;
      item['version'] = latest.manifest.version;
      item['script_url'] = latest.script.toString();
      await _storage.setString('$_indexPrefix$repo', jsonEncode(index));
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
