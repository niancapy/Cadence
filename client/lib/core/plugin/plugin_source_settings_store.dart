import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../player/local_history_store.dart';
import 'plugin_models.dart';

String resolveEffectiveBaseUrl(
    PluginManifest manifest, Map<String, dynamic> prefs) {
  final url =
      prefs.containsKey('_mirror') ? prefs['_mirror'] : manifest.baseUrl;
  if (url is! String ||
      !isPluginHttpsUrl(url) ||
      (url != manifest.baseUrl && !manifest.mirrors.contains(url))) {
    throw const FormatException('Invalid mirror');
  }
  return url;
}

typedef SecretTransform = FutureOr<String> Function(String value);

class PluginSourceSettingsStore {
  final SharedPreferences prefs;
  final SharedPreferencesAsync storage;
  final SecretTransform? encrypt, decrypt;
  PluginSourceSettingsStore(this.prefs,
      {SharedPreferencesAsync? storage, this.encrypt, this.decrypt})
      : storage = storage ?? SharedPreferencesAsync();

  static final _pending = <String, Future<void>>{};
  String _key(PluginManifest source) =>
      'plugin.prefs:${sha256.convert(utf8.encode(jsonEncode([
            source.repoUrl,
            source.id
          ])))}';

  Future<Map<String, dynamic>> _load(String key) async {
    final raw = await storage.getString(key);
    if (raw == null) return {};
    try {
      final data = jsonDecode(raw);
      if (data is Map<String, dynamic>) return data;
    } on FormatException {
      throw const FormatException('Invalid source settings JSON');
    }
    throw const FormatException('Invalid source settings');
  }

  Future<String> _transform(SecretTransform? transform, String value) async {
    if (transform == null) throw StateError('Secret storage unavailable');
    try {
      return await transform(value);
    } on Exception {
      throw StateError('Secret storage failed');
    }
  }

  Future<Map<String, dynamic>> _snapshot(PluginManifest source,
      {bool redact = false, String? only}) async {
    final key = _key(source);
    await _pending[key];
    final data = await _load(key);
    final result = <String, dynamic>{};
    for (final spec in source.effectivePreferences) {
      if (only != null && spec.key != only) continue;
      final stored = data[spec.key];
      if (spec.type == 'secret' && redact) {
        result[spec.key] = '***';
        continue;
      }
      var value = stored ?? spec.defaultValue;
      if (spec.type == 'secret' && stored != null) {
        if (stored is! Map || stored['sealed'] is! String) {
          throw const FormatException('Invalid secret');
        }
        value = await _transform(decrypt, stored['sealed']);
      }
      if (value != null) {
        spec.validate(value);
        result[spec.key] = value;
      }
    }
    return result;
  }

  Future<Map<String, dynamic>> redactedSnapshot(PluginManifest source) =>
      _snapshot(source, redact: true);
  Future<Map<String, dynamic>> readAll(PluginManifest source) =>
      _snapshot(source);
  Future<Object?> read(PluginManifest source, String key) async =>
      (await _snapshot(source, only: key))[key];

  Future<void> write(PluginManifest source, String key, Object value) async {
    final spec =
        source.effectivePreferences.where((s) => s.key == key).firstOrNull;
    if (spec == null) throw const FormatException('Unknown preference');
    spec.validate(value);
    await _mutate(source, (partition) async {
      final data = await _load(partition);
      data[key] = spec.type == 'secret'
          ? {'sealed': await _transform(encrypt, value as String)}
          : value;
      await storage.setString(partition, jsonEncode(data));
    });
  }

  Future<void> revokeNsfw(Iterable<PluginManifest> sources) async {
    await Future.wait(sources.where((source) => source.nsfw).map(removeSource));
  }

  Future<void> reset(PluginManifest source) => removeSource(source);
  Future<void> removeSource(PluginManifest source) =>
      _mutate(source, (key) => storage.remove(key));

  Future<void> _mutate(
      PluginManifest source, Future<void> Function(String) action) async {
    final key = _key(source);
    final previous = _pending[key];
    final done = Completer<void>();
    _pending[key] = done.future;
    try {
      await previous;
      final coord = SharedPrefsSyncCoord.forPrefs(prefs);
      coord.beginOtherStoreWrite();
      var committed = false;
      try {
        await action(key);
        committed = true;
      } finally {
        if (coord.endOtherStoreWrite(committed: committed) &&
            await SharedPrefsSyncCoord.isBoundPrefsActive(prefs)) {
          await coord.syncWithBackend(prefs);
        }
      }
    } finally {
      done.complete();
      if (_pending[key] == done.future) _pending.remove(key);
    }
  }
}
