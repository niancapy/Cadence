import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../protocol/ws_models.dart';
import 'js_plugin_runtime.dart';
import 'plugin_models.dart';

typedef _Entry = ({PluginManifest manifest, Uri script});

class RepositoryNotSubscribedError extends StateError {
  RepositoryNotSubscribedError() : super('Repository not subscribed');
}

class PluginRepositoryService {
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
    final response = await _dio.getUri<String>(url,
        options: Options(
          responseType: ResponseType.plain,
          followRedirects: false,
        ));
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

  /// Only an explicit subscription can authorize a repository for LOAD_MEDIA.
  Future<List<PluginManifest>> subscribe(String repoUrl) async {
    final repo = pluginHttpUri(repoUrl);
    if (repo.scheme != 'https' || repo.hasFragment) {
      throw const FormatException('Expected HTTPS repository index');
    }
    final index = await _fetch(repo);
    final entries = _parse(repo, index);
    await _storage.setString('plugin.index:$repo', index);
    return entries.values.map((entry) => entry.manifest).toList();
  }

  /// The caller owns the returned runtime and must dispose it.
  Future<JsPluginRuntime> ensureInstalled(
      {required String repoUrl, required String pluginId}) async {
    final repo = pluginHttpUri(repoUrl);
    final index = await _storage.getString('plugin.index:$repo');
    if (index == null) throw RepositoryNotSubscribedError();
    final entry = _parse(repo, index)[pluginId];
    if (entry == null) throw StateError('Plugin not in subscribed index');
    final expected = entry.manifest;
    final identity = [
      repo.toString(),
      pluginId,
      expected.version,
      entry.script.toString()
    ];
    final key = 'plugin.script:${jsonEncode(identity)}';
    final cached = await _storage.getString(key);
    final code = cached ?? await _fetch(entry.script);
    final runtime = JsPluginRuntime(dio: _dio, storage: _storage);
    var installed = false;
    try {
      final actual =
          await runtime.loadPluginScript(code, repoUrl: repo.toString());
      if (actual.id != pluginId ||
          actual.version != expected.version ||
          actual.name != expected.name) {
        throw const FormatException('Plugin manifest differs from index');
      }
      if (cached == null) await _storage.setString(key, code);
      installed = true;
      return runtime;
    } finally {
      if (!installed) runtime.dispose();
    }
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
