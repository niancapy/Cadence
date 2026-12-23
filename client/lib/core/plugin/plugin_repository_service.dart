import 'dart:async';
import 'dart:convert';
import 'dart:math' show max;

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../protocol/ws_models.dart';
import 'comic_demo.dart';
import 'js_plugin_runtime.dart';
import 'plugin_models.dart';

typedef _Entry = ({PluginManifest manifest, Uri script});

String _cacheKey(_Entry entry) {
  final plugin = entry.manifest;
  final identity = [
    plugin.repoUrl,
    plugin.id,
    plugin.version,
    entry.script.toString(),
    if (plugin.type == 'comic') plugin.name,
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

class PluginRepositoryService extends ChangeNotifier {
  // A null key component matches every plugin in a repo, or every repo for an ID.
  final _revisions = <(String?, String?), int>{};

  int registrationGeneration(String repoUrl, String id) {
    final local = repoUrl == PluginManifest.localRepoUrl;
    final repo = local ? repoUrl : pluginHttpUri(repoUrl).toString();
    return [
      _revisions[(repo, id)] ?? 0,
      _revisions[(repo, null)] ?? 0,
      _revisions[(null, id)] ?? 0,
      if (!local) _revisions[(null, null)] ?? 0,
    ].reduce(max);
  }

  void _changed(String? repo, String? id) {
    _revisions[(repo, id)] = ++_nextGeneration;
    notifyListeners();
  }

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
      final manifest = PluginManifest.validated(item, repoUrl: repo.toString());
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

  Future<Iterable<String>> _scriptKeys(Uri repo) async {
    final prefix = 'plugin.script:[${jsonEncode(repo.toString())},';
    return (await _storage.getKeys()).where((key) => key.startsWith(prefix));
  }

  Future<String?> _cachedScript(String key) async {
    final source = await _storage.getString(key);
    return source == '' ? null : source;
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
      final key = '$_indexPrefix$repo';
      final previous = await _storage.getString(key);
      final replacements = <_Entry, String>{};
      if (previous != null) {
        for (final old in _parse(repo, previous).values) {
          final next = entries[old.manifest.id];
          if (next == null) continue;
          if (old.manifest.type != next.manifest.type) {
            throw const FormatException('Plugin type changed');
          }
          // Keep installed comics readable offline until the replacement validates.
          if (next.manifest.type == 'comic' &&
              _cacheKey(old) != _cacheKey(next) &&
              await isPluginEnabled(next.manifest.id) &&
              await _cachedScript(_cacheKey(old)) != null) {
            replacements[next] = await _fetch(next.script);
          }
        }
      }
      await _serialized(() async {
        void checkGeneration() {
          if (_subscriptionsBlocked ||
              _pendingSubscriptions[repo] != generation) {
            throw RepositoryNotSubscribedError();
          }
        }

        checkGeneration();
        final active = await _storage.getString(key);
        if (active == null) {
          // A failed unsubscribe may have left executable code under any version.
          // Erase it before granting access, even when remove() still fails.
          for (final orphan in await _scriptKeys(repo)) {
            await _storage.setString(orphan, '');
          }
          checkGeneration();
        }
        if (replacements.isNotEmpty && active != previous) {
          throw ObsoletePluginUpdateError('刷新期间插件已变更，请重新刷新');
        }
        for (final replacement in replacements.entries) {
          final plugin = replacement.key.manifest;
          await _requireEnabled(plugin.id);
          checkGeneration();
          final runtime = await _load(plugin, replacement.value);
          runtime.dispose();
        }
        for (final replacement in replacements.entries) {
          checkGeneration();
          await _storage.setString(
              _cacheKey(replacement.key), replacement.value);
        }
        checkGeneration();
        await _storage.setString(key, index);
        _changed(repo.toString(), null);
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
      _changed(repo.toString(), null);
      for (final key in await _scriptKeys(repo)) {
        await _storage.remove(key);
      }
    });
  }

  // Keep the damaged catalog intact until the user explicitly resets it.
  void quarantineSubscriptions() {
    _subscriptionsBlocked = true;
    _changed(null, null);
  }

  Future<void> resetSubscriptions() async {
    for (final key in await _storage.getKeys()) {
      if (key.startsWith(_indexPrefix)) {
        await unsubscribe(key.substring(_indexPrefix.length));
      }
    }
    _subscriptionsBlocked = false;
  }

  Future<void> removeLocalPlugin(String pluginId) => _serialized(() async {
        await _storage.remove('$_localPrefix$pluginId');
        _changed(PluginManifest.localRepoUrl, pluginId);
      });

  Future<void> setPluginEnabled(String pluginId, bool enabled) =>
      _serialized(() async {
        await _storage.setString(
            'plugin.enabled:$pluginId', enabled.toString());
        _changed(null, pluginId);
      });

  Future<bool> hasEnablementSetting(String id) async =>
      await _storage.getString('plugin.enabled:$id') != null;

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
    return PluginManifest.validated(data, repoUrl: PluginManifest.localRepoUrl);
  }

  Future<PluginManifest> importLocalPlugin({
    required String id,
    required String name,
    required String version,
    required String sourceCode,
  }) =>
      _importLocal(id, name, version, sourceCode, 'video');

  Future<PluginManifest> importLocalComicPlugin({
    required String id,
    required String name,
    required String version,
    required String sourceCode,
  }) =>
      _importLocal(id, name, version, sourceCode, 'comic');

  Future<PluginManifest> importComicDemo() => importLocalComicPlugin(
        id: 'mock_comic_demo',
        name: '离线漫画演示源',
        version: '1.0.0',
        sourceCode: comicDemoSource,
      );

  Future<PluginManifest> _importLocal(String id, String name, String version,
      String sourceCode, String type) async {
    if (!RegExp(r'^[a-zA-Z0-9_-]+(?:\.[a-zA-Z0-9_-]+)*$').hasMatch(id)) {
      throw const FormatException('Invalid plugin ID');
    }
    logicalEpisodeId(id);
    if (sourceCode.trim().isEmpty) throw const FormatException('Empty script');
    final manifest = PluginManifest.validated({
      'id': id,
      'name': name,
      'version': version,
      'type': type,
    }, repoUrl: PluginManifest.localRepoUrl);
    final code =
        '$sourceCode\nglobalThis.manifest ??= ${jsonEncode(manifest.toJson())};';
    final runtime = await _load(manifest, code);
    runtime.dispose();
    await _serialized(() async {
      final previous = await _storage.getString('$_localPrefix$id');
      if (previous != null &&
          _localManifest(id, jsonDecode(previous)).type != type) {
        throw const FormatException('Plugin type changed');
      }
      await _storage.setString(
          '$_localPrefix$id',
          jsonEncode({
            ...manifest.toJson(),
            'source': code,
          }));
      _changed(PluginManifest.localRepoUrl, id);
    });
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

  Future<Set<String>> subscribedUrls() async => {
        for (final key in await _storage.getKeys())
          if (key.startsWith(_indexPrefix)) key.substring(_indexPrefix.length),
      };

  Future<String> localSource(String id) async =>
      (await _localRegistration(id))['source'] as String;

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

  /// Room submissions and stream reuse need authorization without script execution.
  Future<void> checkPlaybackAuthorization(SharedMediaDescriptor media) async {
    if (media.repoUrl.isEmpty) {
      await _serialized(() => _requireEnabled(media.pluginId));
      return;
    }
    await _authorization(media.repoUrl, media.pluginId, 'video');
  }

  Future<PluginManifest> checkComicAuthorization({
    required String repoUrl,
    required String pluginId,
  }) =>
      _authorization(repoUrl, pluginId, 'comic');

  Future<PluginManifest> _authorization(
          String repoUrl, String pluginId, String type) =>
      _serialized(() async {
        await _requireEnabled(pluginId);
        final PluginManifest plugin;
        if (repoUrl == PluginManifest.localRepoUrl) {
          plugin = _localManifest(pluginId, await _localRegistration(pluginId));
        } else {
          final repo = pluginHttpUri(repoUrl);
          plugin =
              _subscribedPlugin(repo, await _subscribedIndex(repo), pluginId)
                  .manifest;
        }
        if (plugin.type != type) throw StateError('Expected $type plugin');
        return plugin;
      });

  /// The caller owns the returned runtime and must dispose it.
  Future<JsPluginRuntime> ensureInstalled(
          {required String repoUrl, required String pluginId}) =>
      _install(repoUrl, pluginId);

  Future<JsPluginRuntime> _install(String repoUrl, String pluginId,
      {String? type}) async {
    void checkType(PluginManifest plugin) {
      if (type != null && plugin.type != type) {
        throw StateError('Expected $type plugin');
      }
    }

    if (repoUrl == PluginManifest.localRepoUrl) {
      return _serialized(() async {
        await _requireEnabled(pluginId);
        final data = await _localRegistration(pluginId);
        final manifest = _localManifest(pluginId, data);
        checkType(manifest);
        return _load(manifest, data['source']);
      });
    }
    final generation = registrationGeneration(repoUrl, pluginId);
    await _requireEnabled(pluginId);
    final repo = pluginHttpUri(repoUrl);
    final index = await _subscribedIndex(repo);
    final entry = _subscribedPlugin(repo, index, pluginId);
    checkType(entry.manifest);
    final key = _cacheKey(entry);
    final cached = await _cachedScript(key);
    final code = cached ?? await _fetch(entry.script);
    return _serialized(() async {
      await _requireEnabled(pluginId);
      final active = await _subscribedIndex(repo);
      if (generation != registrationGeneration(repoUrl, pluginId)) {
        throw StateError('Plugin changed during install');
      }
      if (active != index) {
        final current = _parse(repo, active)[pluginId];
        if (current == null ||
            _cacheKey(current) != key ||
            current.manifest.name != entry.manifest.name ||
            current.manifest.type != entry.manifest.type) {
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
    final generation = _nextGeneration;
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
              await _cachedScript(_cacheKey(entry)) != null &&
              await isPluginEnabled(entry.manifest.id))
            entry,
      ];
      if (installed.isEmpty) continue;
      final latest = _parse(repo, await _fetch(repo));
      for (final entry in installed) {
        final current = entry.manifest;
        final next = latest[current.id]?.manifest;
        if (next != null &&
            next.type == current.type &&
            _isNewer(next.version, current.version)) {
          updates.add(PluginUpdateInfo(current: current, latest: next));
        }
      }
    }
    return _serialized(() async {
      final valid = <PluginUpdateInfo>[];
      for (final update in updates) {
        final plugin = update.current;
        if (registrationGeneration(plugin.repoUrl, plugin.id) > generation ||
            !await isPluginEnabled(plugin.id)) {
          continue;
        }
        final raw = await _storage.getString('$_indexPrefix${plugin.repoUrl}');
        if (raw == null || _subscriptionsBlocked) continue;
        final current =
            _parse(pluginHttpUri(plugin.repoUrl), raw)[plugin.id]?.manifest;
        if (current?.version == plugin.version &&
            current?.type == plugin.type) {
          valid.add(update);
        }
      }
      return valid;
    });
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
    final generation = registrationGeneration(current.repoUrl, pluginId);
    final repo = pluginHttpUri(current.repoUrl);
    final latest = _parse(repo, await _fetch(repo))[pluginId];
    if (latest == null) {
      throw ObsoletePluginUpdateError('远端索引已移除该插件，请重新检查更新');
    }
    if (latest.manifest.type != current.type) {
      throw const FormatException('Plugin type changed');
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
      if (generation != registrationGeneration(current.repoUrl, pluginId) ||
          item == null ||
          item['version'] != current.version ||
          item['type'] != current.type) {
        throw ObsoletePluginUpdateError('升级期间插件已变更，请重新检查更新');
      }
      final runtime =
          await _load(latest.manifest, code, cacheKey: _cacheKey(latest));
      runtime.dispose();
      item['name'] = latest.manifest.name;
      item['version'] = latest.manifest.version;
      item['script_url'] = latest.script.toString();
      await _storage.setString('$_indexPrefix$repo', jsonEncode(index));
      _changed(repo.toString(), pluginId);
    });
    return latest.manifest;
  }

  Future<T> _withPlugin<T>(String repoUrl, String pluginId, String type,
      Future<T> Function(JsPluginRuntime) action) async {
    final generation = registrationGeneration(repoUrl, pluginId);
    final runtime = await _install(repoUrl, pluginId, type: type);
    try {
      final result = await action(runtime);
      if (type == 'comic') {
        final current =
            await checkComicAuthorization(repoUrl: repoUrl, pluginId: pluginId);
        if (current.version != runtime.manifest!.version ||
            generation != registrationGeneration(repoUrl, pluginId)) {
          throw StateError('Comic plugin changed during request');
        }
      }
      return result;
    } finally {
      runtime.dispose();
    }
  }

  Future<List<MediaSearchItem>> searchComics({
    required String repoUrl,
    required String pluginId,
    required String keyword,
    int page = 1,
  }) =>
      _withPlugin(repoUrl, pluginId, 'comic',
          (runtime) => runtime.search(keyword, page: page));

  Future<ComicDetail> getComicDetail({
    required String repoUrl,
    required String pluginId,
    required String comicId,
  }) =>
      _withPlugin(repoUrl, pluginId, 'comic',
          (runtime) => runtime.getComicDetail(comicId));

  Future<List<ComicPage>> resolveComicChapterPages({
    required String repoUrl,
    required String pluginId,
    required String comicId,
    required String chapterId,
  }) async {
    // Reject invalid room coordinates before downloading or executing any script.
    logicalComicId(pluginId);
    logicalComicId(comicId);
    logicalComicId(chapterId);
    return _withPlugin(repoUrl, pluginId, 'comic',
        (runtime) => runtime.getChapterPages(comicId, chapterId));
  }

  Future<PluginSearchResult> searchAcrossEnabledPlugins(String keyword) =>
      _searchEnabled(keyword, 'video', 1);

  Future<PluginSearchResult> searchComicsAcrossEnabledPlugins(String keyword,
          {int page = 1}) =>
      _searchEnabled(keyword, 'comic', page);

  Future<PluginSearchResult> _searchEnabled(
      String keyword, String type, int page) async {
    final plugins =
        (await listPlugins()).where((plugin) => plugin.type == type);
    final results = await Future.wait(plugins.map((plugin) async {
      PluginSearchResult failure(Object error) => PluginSearchResult(
          items: const [],
          failures: [PluginSearchFailure(plugin: plugin, error: error)]);
      try {
        final items = await _withPlugin(plugin.repoUrl, plugin.id, type,
            (runtime) => runtime.search(keyword, page: page));
        return PluginSearchResult(
            items: [for (final item in items) (plugin: plugin, item: item)],
            failures: const []);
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
    return _withPlugin(media.repoUrl, media.pluginId, 'video',
        (runtime) => runtime.getPlayUrl(media.epId));
  }

  @override
  void dispose() {
    super.dispose();
    if (_ownsDio) _dio.close(force: true);
  }
}
