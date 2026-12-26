import 'dart:convert';
import 'dart:io' show InternetAddress, InternetAddressType;
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show immutable;

import '../comic/comic_models.dart' show comicText, storedDisplayText;
import 'plugin_models.dart';
import 'source_preferences.dart';

const _maxIndexBytes = 1024 * 1024;
const _maxManifestBytes = 64 * 1024;
const _maxMainJsBytes = 4 * 1024 * 1024;

final _moduleIdPattern = RegExp(r'^[a-z0-9][a-z0-9_-]{0,31}$');
final _semverPattern = RegExp(r'^\d+\.\d+\.\d+$');
final _sha256Pattern = RegExp(r'^[0-9a-f]{64}$');
final _repoPattern = RegExp(r'^[A-Za-z0-9._-]+/[A-Za-z0-9._-]+$');
final _tagPattern = RegExp(r'^[A-Za-z0-9._+-]{1,128}$');
final _controlChars = RegExp(r'[\x00-\x1f\x7f]');
final _descriptionControlChars = RegExp(r'[\x00-\x08\x0b\x0c\x0e-\x1f\x7f]');
final _dnsLabelPattern = RegExp(r'^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$');
final _canonicalIpv4Pattern = RegExp(r'^(?:0|[1-9]\d{0,2})(?:\.(?:0|[1-9]\d{0,2})){3}$');

const _knownCapabilities = <String>{
  'search',
  'account',
  'suggestions',
  'recommendations',
  'danmaku',
  'devices',
  'rankings',
  'seasons',
  'cover',
  'coverDecrypt',
  'metadata',
  'catalogState',
  'mediaAuth',
};

bool _constantTimeEquals(String a, String b) {
  if (a.length != b.length) return false;
  var diff = 0;
  for (var i = 0; i < a.length; i++) {
    diff |= a.codeUnitAt(i) ^ b.codeUnitAt(i);
  }
  return diff == 0;
}

String _stripBom(String raw) =>
    raw.startsWith('\uFEFF') ? raw.substring(1) : raw;

String _normalizeStaticHostPattern(Object? raw) {
  if (raw is! String || raw.isEmpty || _controlChars.hasMatch(raw)) {
    throw const FormatException('Invalid guoapp host pattern');
  }
  if (raw != raw.trim() ||
      raw.contains(RegExp(r'[\s/\\?#@^%]')) ||
      raw.contains('://')) {
    throw const FormatException('Invalid guoapp host pattern');
  }
  final lower = raw.toLowerCase();
  if (lower.startsWith('*.')) {
    final suffix = lower.substring(2);
    if (suffix.isEmpty ||
        suffix.contains('*') ||
        suffix.contains(':') ||
        suffix.startsWith('.') ||
        suffix.endsWith('.') ||
        suffix.length > 253) {
      throw const FormatException('Invalid wildcard host pattern');
    }
    final labels = suffix.split('.');
    if (labels.length < 2 ||
        labels.any((label) => !_dnsLabelPattern.hasMatch(label)) ||
        _canonicalIpv4Pattern.hasMatch(suffix)) {
      throw const FormatException('Invalid wildcard host pattern');
    }
    return lower;
  }
  if (lower.contains('*')) {
    throw const FormatException('Invalid wildcard host pattern');
  }
  // Allow bracketed or bare IPv6 literals syntactically so network guard can
  // inspect and enforce SSRF/loopback policy at runtime.
  if (lower.contains(':')) {
    final stripped = lower.startsWith('[') && lower.endsWith(']')
        ? lower.substring(1, lower.length - 1)
        : lower;
    final parsed = InternetAddress.tryParse(stripped);
    if (parsed == null || parsed.type != InternetAddressType.IPv6) {
      throw const FormatException('Invalid IPv6 host pattern');
    }
    return stripped;
  }
  if (lower.startsWith('.') || lower.endsWith('.') || lower.length > 253) {
    throw const FormatException('Invalid guoapp host pattern');
  }
  if (_canonicalIpv4Pattern.hasMatch(lower)) {
    final parsed = InternetAddress.tryParse(lower);
    if (parsed == null || parsed.type != InternetAddressType.IPv4) {
      throw const FormatException('Invalid IPv4 host pattern');
    }
    return lower;
  }
  final labels = lower.split('.');
  if (labels.any((label) => !_dnsLabelPattern.hasMatch(label))) {
    throw const FormatException('Invalid guoapp host pattern');
  }
  return lower;
}

bool _matchesStaticHostList(List<String> patterns, String host) {
  final normalized = host.toLowerCase();
  for (final pattern in patterns) {
    if (pattern.startsWith('*.')) {
      final suffix = pattern.substring(1); // '.example.com'
      if (normalized.endsWith(suffix) && normalized.length > suffix.length) {
        return true;
      }
    } else if (pattern == normalized) {
      return true;
    }
  }
  return false;
}

String _safeDisplayName(String raw, {required String fallback}) {
  final trimmed = raw.trim();
  if (trimmed.isNotEmpty) {
    try {
      return comicText(trimmed);
    } on FormatException {
      final sanitized = storedDisplayText(trimmed).trim();
      if (sanitized.isNotEmpty) return sanitized;
    }
  }
  return fallback;
}

String _safeDescription(String raw) {
  final collapsed = raw.replaceAll(RegExp(r'[\r\n\t]+'), ' ').trim();
  if (collapsed.isEmpty) return '';
  var cleaned = storedDisplayText(collapsed).trim();
  if (cleaned.runes.length > 240) {
    cleaned = String.fromCharCodes(cleaned.runes.take(240));
  }
  return cleaned;
}

bool _listEquals<T>(List<T> a, List<T> b) {
  if (identical(a, b)) return true;
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

String _parseGuoappLang(Map<String, dynamic> map) {
  String? resolved;
  for (final key in const ['lang', 'language', 'locale']) {
    if (!map.containsKey(key)) continue;
    final candidate = ExtensionLanguageCatalog.tryNormalizeOptionalTag(map[key]);
    resolved ??= candidate;
  }
  return resolved ?? 'zh';
}

@immutable
class GuoappDynamicHostPolicy {
  final String mode; // 'discovered' | 'script'
  final List<String> sources;
  final int max; // 1..8, default 4
  final bool httpsOnly; // default true
  final bool includeSubdomains;

  const GuoappDynamicHostPolicy({
    required this.mode,
    this.sources = const [],
    this.max = 4,
    this.httpsOnly = true,
    this.includeSubdomains = false,
  });

  bool get isScript => mode == 'script';
  bool get isDiscovered => mode == 'discovered';

  String get fingerprint {
    final canonical = jsonEncode({
      'mode': mode,
      'sources': sources,
      'max': max,
      'httpsOnly': httpsOnly,
      'includeSubdomains': includeSubdomains,
    });
    return sha256.convert(utf8.encode(canonical)).toString();
  }

  factory GuoappDynamicHostPolicy.fromJson(
    Map<String, dynamic> json, {
    required int api,
    required List<String> staticHosts,
  }) {
    if (api != 2) {
      throw const FormatException('dynamicHosts requires api 2');
    }
    final mode = json['mode'];
    if (mode is! String || (mode != 'discovered' && mode != 'script')) {
      throw const FormatException('Invalid dynamicHosts mode');
    }

    final rawMax = json.containsKey('max') ? json['max'] : 4;
    if (rawMax is! int || rawMax < 1 || rawMax > 8) {
      throw const FormatException('Invalid dynamicHosts max');
    }

    final rawHttpsOnly = json.containsKey('httpsOnly') ? json['httpsOnly'] : true;
    if (rawHttpsOnly is! bool) {
      throw const FormatException('Invalid dynamicHosts httpsOnly');
    }

    final rawIncludeSubdomains = json.containsKey('includeSubdomains')
        ? json['includeSubdomains']
        : false;
    if (rawIncludeSubdomains is! bool) {
      throw const FormatException('Invalid dynamicHosts includeSubdomains');
    }

    final normalizedStatic = staticHosts
        .map((h) => _normalizeStaticHostPattern(h))
        .toList(growable: false);

    final sources = <String>[];
    final seenSources = <String>{};
    if (json.containsKey('sources') && json['sources'] != null) {
      final rawSources = json['sources'];
      if (rawSources is! List) {
        throw const FormatException('Invalid dynamicHosts sources');
      }
      for (final item in rawSources) {
        final uri = pluginHttpUri(item);
        if (uri.hasFragment) {
          throw const FormatException('dynamicHosts source cannot have fragment');
        }
        final host = uri.host.toLowerCase();
        if (!_matchesStaticHostList(normalizedStatic, host)) {
          throw const FormatException(
            'dynamicHosts source host must be declared in manifest hosts',
          );
        }
        final normalizedUrl = uri.toString();
        if (seenSources.add(normalizedUrl)) {
          sources.add(normalizedUrl);
        }
      }
    }
    if (mode == 'discovered' && sources.isEmpty) {
      throw const FormatException(
        'dynamicHosts discovered mode requires at least one source URL',
      );
    }

    return GuoappDynamicHostPolicy(
      mode: mode,
      sources: List.unmodifiable(sources),
      max: rawMax,
      httpsOnly: rawHttpsOnly,
      includeSubdomains: rawIncludeSubdomains,
    );
  }

  Map<String, dynamic> toJson() => {
        'mode': mode,
        if (sources.isNotEmpty) 'sources': sources,
        'max': max,
        'httpsOnly': httpsOnly,
        'includeSubdomains': includeSubdomains,
      };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is GuoappDynamicHostPolicy &&
          other.mode == mode &&
          _listEquals(other.sources, sources) &&
          other.max == max &&
          other.httpsOnly == httpsOnly &&
          other.includeSubdomains == includeSubdomains;

  @override
  int get hashCode => Object.hash(
        mode,
        Object.hashAll(sources),
        max,
        httpsOnly,
        includeSubdomains,
      );
}

@immutable
class GuoappManifest {
  final String id; // ^[a-z0-9][a-z0-9_-]{0,31}$
  final String name;
  final String version;
  final String description;
  final int api; // 1 | 2
  final bool adult;
  final String lang;
  final List<String> hosts;
  final GuoappDynamicHostPolicy? dynamicHosts;
  final List<String> capabilities;
  final String baseUrl;
  final bool allowEmptyCatalog;
  final bool noHostRotation;
  final bool keepDetailEpisodes;
  final List<String> mediaAuthPaths;

  const GuoappManifest({
    required this.id,
    required this.name,
    required this.version,
    this.description = '',
    required this.api,
    required this.adult,
    this.lang = 'zh',
    required this.hosts,
    this.dynamicHosts,
    this.capabilities = const [],
    this.baseUrl = '',
    this.allowEmptyCatalog = false,
    this.noHostRotation = false,
    this.keepDetailEpisodes = false,
    this.mediaAuthPaths = const [],
  });

  bool get supportsSearch => capabilities.contains('search');
  bool get requiresAccount => capabilities.contains('account');
  bool get usesMediaAuth => capabilities.contains('mediaAuth');

  /// Checks whether [host] matches any static pattern in [hosts].
  bool matchesStaticHost(String host) => _matchesStaticHostList(hosts, host);

  static GuoappManifest parse(String rawJson) {
    if (utf8.encode(rawJson).length > _maxManifestBytes) {
      throw const FormatException('Guoapp manifest exceeds 64 KiB limit');
    }
    final Object? decoded;
    try {
      decoded = jsonDecode(_stripBom(rawJson));
    } on FormatException {
      throw const FormatException('Invalid guoapp manifest JSON');
    }
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Guoapp manifest must be a JSON object');
    }

    final id = decoded['id'];
    if (id is! String || !_moduleIdPattern.hasMatch(id)) {
      throw const FormatException('Invalid guoapp module id');
    }

    final name = decoded['name'];
    if (name is! String ||
        name.trim().isEmpty ||
        _controlChars.hasMatch(name)) {
      throw const FormatException('Invalid guoapp module name');
    }

    final version = decoded['version'];
    if (version is! String || !_semverPattern.hasMatch(version)) {
      throw const FormatException('Invalid guoapp module version');
    }

    final runtime = decoded['runtime'];
    if (runtime != 'js') {
      throw const FormatException('Unsupported guoapp module runtime');
    }

    final api = decoded['api'];
    if (api is! int || (api != 1 && api != 2)) {
      throw const FormatException('Unsupported guoapp module api');
    }

    final adult = decoded['adult'];
    if (adult is! bool) {
      throw const FormatException('Guoapp module adult flag must be a boolean');
    }

    final rawDescription =
        decoded.containsKey('description') ? decoded['description'] : '';
    if (rawDescription is! String ||
        _descriptionControlChars.hasMatch(rawDescription)) {
      throw const FormatException('Invalid guoapp module description');
    }

    final hosts = <String>[];
    final seenHosts = <String>{};
    if (decoded.containsKey('hosts') && decoded['hosts'] != null) {
      final rawHosts = decoded['hosts'];
      if (rawHosts is! List) {
        throw const FormatException('Invalid guoapp module hosts');
      }
      for (final entry in rawHosts) {
        final normalized = _normalizeStaticHostPattern(entry);
        if (seenHosts.add(normalized)) {
          hosts.add(normalized);
        }
      }
    }

    GuoappDynamicHostPolicy? dynamicHosts;
    if (decoded.containsKey('dynamicHosts') &&
        decoded['dynamicHosts'] != null) {
      final rawDynamic = decoded['dynamicHosts'];
      if (rawDynamic is! Map<String, dynamic>) {
        throw const FormatException('Invalid guoapp dynamicHosts');
      }
      dynamicHosts = GuoappDynamicHostPolicy.fromJson(
        rawDynamic,
        api: api,
        staticHosts: hosts,
      );
    }

    if (hosts.isEmpty && dynamicHosts?.isScript != true) {
      throw const FormatException(
        'Guoapp manifest must declare at least one host',
      );
    }

    final capabilities = <String>[];
    final seenCaps = <String>{};
    if (decoded.containsKey('capabilities') &&
        decoded['capabilities'] != null) {
      final rawCaps = decoded['capabilities'];
      if (rawCaps is! List) {
        throw const FormatException('Invalid guoapp module capabilities');
      }
      for (final cap in rawCaps) {
        if (cap is! String || !_knownCapabilities.contains(cap)) {
          throw const FormatException('Unknown guoapp module capability');
        }
        if (seenCaps.add(cap)) {
          capabilities.add(cap);
        }
      }
    }

    var baseUrl = '';
    if (decoded.containsKey('baseUrl') && decoded['baseUrl'] != null) {
      final rawBase = decoded['baseUrl'];
      if (rawBase is! String) {
        throw const FormatException('Invalid guoapp module baseUrl');
      }
      if (rawBase.isNotEmpty) {
        final uri = pluginHttpUri(rawBase);
        if (uri.hasFragment) {
          throw const FormatException('Guoapp module baseUrl cannot have fragment');
        }
        baseUrl = uri.toString();
      }
    }

    final map = decoded;
    bool parseBoolFlag(String key) {
      if (!map.containsKey(key) || map[key] == null) return false;
      final value = map[key];
      if (value is! bool) {
        throw FormatException('Invalid guoapp module flag $key');
      }
      return value;
    }

    final allowEmptyCatalog = parseBoolFlag('allowEmptyCatalog');
    final noHostRotation = parseBoolFlag('noHostRotation');
    final keepDetailEpisodes = parseBoolFlag('keepDetailEpisodes');

    final mediaAuthPaths = <String>[];
    if (decoded.containsKey('mediaAuthPaths') &&
        decoded['mediaAuthPaths'] != null) {
      final rawPaths = decoded['mediaAuthPaths'];
      if (rawPaths is! List) {
        throw const FormatException('Invalid guoapp mediaAuthPaths');
      }
      for (final item in rawPaths) {
        if (item is! String ||
            item.isEmpty ||
            !item.startsWith('/') ||
            _controlChars.hasMatch(item)) {
          throw const FormatException('Invalid guoapp mediaAuthPaths entry');
        }
        mediaAuthPaths.add(item);
      }
    }

    final lang = _parseGuoappLang(decoded);

    return GuoappManifest(
      id: id,
      name: name.trim(),
      version: version,
      description: rawDescription,
      api: api,
      adult: adult,
      lang: lang,
      hosts: List.unmodifiable(hosts),
      dynamicHosts: dynamicHosts,
      capabilities: List.unmodifiable(capabilities),
      baseUrl: baseUrl,
      allowEmptyCatalog: allowEmptyCatalog,
      noHostRotation: noHostRotation,
      keepDetailEpisodes: keepDetailEpisodes,
      mediaAuthPaths: List.unmodifiable(mediaAuthPaths),
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'version': version,
        'runtime': 'js',
        'api': api,
        'adult': adult,
        if (lang != 'zh') 'lang': lang,
        'hosts': hosts,
        if (description.isNotEmpty) 'description': description,
        if (dynamicHosts != null) 'dynamicHosts': dynamicHosts!.toJson(),
        if (capabilities.isNotEmpty) 'capabilities': capabilities,
        if (baseUrl.isNotEmpty) 'baseUrl': baseUrl,
        if (allowEmptyCatalog) 'allowEmptyCatalog': allowEmptyCatalog,
        if (noHostRotation) 'noHostRotation': noHostRotation,
        if (keepDetailEpisodes) 'keepDetailEpisodes': keepDetailEpisodes,
        if (mediaAuthPaths.isNotEmpty) 'mediaAuthPaths': mediaAuthPaths,
      };

  /// Converts to a Cadence Spec v2 video PluginManifest (`engine: 'guoapp'`).
  PluginManifest toPluginManifest({
    required String repoUrl,
    required String mainJsSha256,
  }) {
    if (mainJsSha256.isNotEmpty && !_sha256Pattern.hasMatch(mainJsSha256)) {
      throw const FormatException('Invalid main.js SHA-256');
    }
    var safeBaseUrl = '';
    if (baseUrl.isNotEmpty) {
      final uri = pluginHttpUri(baseUrl);
      if (!uri.hasFragment) {
        safeBaseUrl = uri.toString();
      }
    }
    final normalizedLang =
        ExtensionLanguageCatalog.tryNormalizeOptionalTag(lang) ?? 'zh';
    return PluginManifest(
      id: id,
      name: _safeDisplayName(name, fallback: id),
      version: version,
      type: 'video',
      repoUrl: repoUrl,
      schemaVersion: 2,
      lang: normalizedLang,
      nsfw: adult,
      contentWarning: adult ? 'nsfw' : 'safe',
      baseUrl: safeBaseUrl,
      capabilities: const ['popular', 'latest', 'search', 'detail', 'streams'],
      sha256: mainJsSha256,
      description: _safeDescription(description),
      engine: 'guoapp',
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is GuoappManifest &&
          other.id == id &&
          other.name == name &&
          other.version == version &&
          other.description == description &&
          other.api == api &&
          other.adult == adult &&
          other.lang == lang &&
          _listEquals(other.hosts, hosts) &&
          other.dynamicHosts == dynamicHosts &&
          _listEquals(other.capabilities, capabilities) &&
          other.baseUrl == baseUrl &&
          other.allowEmptyCatalog == allowEmptyCatalog &&
          other.noHostRotation == noHostRotation &&
          other.keepDetailEpisodes == keepDetailEpisodes &&
          _listEquals(other.mediaAuthPaths, mediaAuthPaths);

  @override
  int get hashCode => Object.hash(
        id,
        name,
        version,
        description,
        api,
        adult,
        lang,
        Object.hashAll(hosts),
        dynamicHosts,
        Object.hashAll(capabilities),
        baseUrl,
        allowEmptyCatalog,
        noHostRotation,
        keepDetailEpisodes,
        Object.hashAll(mediaAuthPaths),
      );
}

void _validateRepoAndTag(String repo, String tag) {
  if (!_repoPattern.hasMatch(repo)) {
    throw const FormatException('Invalid guoapp index repo');
  }
  final parts = repo.split('/');
  if (parts.length != 2 ||
      parts[0] == '.' ||
      parts[0] == '..' ||
      parts[1] == '.' ||
      parts[1] == '..') {
    throw const FormatException('Invalid guoapp index repo');
  }
  if (!_tagPattern.hasMatch(tag) || tag == '.' || tag == '..') {
    throw const FormatException('Invalid guoapp index tag');
  }
}

@immutable
class GuoappIndexEntry {
  final String id;
  final String name;
  final String version;
  final String description;
  final int api;
  final bool adult;
  final String lang;
  final String repo; // owner/name
  final String tag; // vX.Y.Z
  final String manifestSha256;
  final String mainJsSha256;

  const GuoappIndexEntry({
    required this.id,
    required this.name,
    required this.version,
    this.description = '',
    required this.api,
    required this.adult,
    this.lang = 'zh',
    required this.repo,
    required this.tag,
    required this.manifestSha256,
    required this.mainJsSha256,
  });

  /// Resolves same-origin HTTPS URL for 'manifest.json' or 'main.js'.
  Uri resolveFileUri(Uri indexUri, String fileName) {
    if (fileName != 'manifest.json' && fileName != 'main.js') {
      throw const FormatException('Unsupported guoapp module file');
    }
    final rawIndex = indexUri.toString();
    if (RegExp(r'[\x00-\x1f\x7f\\]').hasMatch(rawIndex) ||
        indexUri.scheme != 'https' ||
        indexUri.host.isEmpty ||
        indexUri.userInfo.isNotEmpty ||
        indexUri.hasFragment) {
      throw const FormatException('Guoapp index URL must be strict HTTPS');
    }
    _validateRepoAndTag(repo, tag);

    final host = indexUri.host.toLowerCase();
    final port = indexUri.hasPort ? indexUri.port : null;
    final Uri resolved;
    if (host == 'raw.githubusercontent.com') {
      resolved = Uri(
        scheme: 'https',
        host: indexUri.host,
        port: port,
        path: '/$repo/$tag/$fileName',
      );
    } else if (host == 'cdn.jsdelivr.net' ||
        (host.endsWith('.jsdelivr.net') &&
            host.length > '.jsdelivr.net'.length)) {
      resolved = Uri(
        scheme: 'https',
        host: indexUri.host,
        port: port,
        path: '/gh/$repo@$tag/$fileName',
      );
    } else {
      final base = Uri(
        scheme: 'https',
        host: indexUri.host,
        port: port,
        path: indexUri.path.isEmpty ? '/' : indexUri.path,
      );
      resolved = base.resolve('$repo/$tag/$fileName');
    }

    if (resolved.scheme != 'https' ||
        resolved.origin != indexUri.origin ||
        resolved.userInfo.isNotEmpty ||
        resolved.hasFragment) {
      throw const FormatException('Resolved file URI escaped index origin');
    }
    return resolved;
  }

  PluginManifest toPluginManifest({required String repoUrl}) => PluginManifest(
        id: id,
        name: _safeDisplayName(name, fallback: id),
        version: version,
        type: 'video',
        repoUrl: repoUrl,
        schemaVersion: 2,
        lang: ExtensionLanguageCatalog.tryNormalizeOptionalTag(lang) ?? 'zh',
        nsfw: adult,
        contentWarning: adult ? 'nsfw' : 'safe',
        capabilities: const [
          'popular',
          'latest',
          'search',
          'detail',
          'streams',
        ],
        sha256: mainJsSha256,
        description: _safeDescription(description),
        engine: 'guoapp',
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'version': version,
        if (description.isNotEmpty) 'description': description,
        'api': api,
        'adult': adult,
        if (lang != 'zh') 'lang': lang,
        'repo': repo,
        'tag': tag,
        'manifestSha256': manifestSha256,
        'mainJsSha256': mainJsSha256,
      };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is GuoappIndexEntry &&
          other.id == id &&
          other.name == name &&
          other.version == version &&
          other.description == description &&
          other.api == api &&
          other.adult == adult &&
          other.lang == lang &&
          other.repo == repo &&
          other.tag == tag &&
          other.manifestSha256 == manifestSha256 &&
          other.mainJsSha256 == mainJsSha256;

  @override
  int get hashCode => Object.hash(
        id,
        name,
        version,
        description,
        api,
        adult,
        lang,
        repo,
        tag,
        manifestSha256,
        mainJsSha256,
      );
}

class GuoappIndexParser {
  static bool isGuoappIndex(Map<String, dynamic> decoded) =>
      decoded['format'] == 1 && decoded['modules'] is List;

  static List<GuoappIndexEntry> parse(String rawJson) {
    if (utf8.encode(rawJson).length > _maxIndexBytes) {
      throw const FormatException('Guoapp index exceeds 1 MiB limit');
    }
    final Object? decoded;
    try {
      decoded = jsonDecode(_stripBom(rawJson));
    } on FormatException {
      throw const FormatException('Invalid guoapp index JSON');
    }
    if (decoded is! Map<String, dynamic> || !isGuoappIndex(decoded)) {
      throw const FormatException('Expected guoapp format:1 index');
    }

    final rawModules = decoded['modules'] as List<dynamic>;
    final selected = <String, GuoappIndexEntry>{};
    final seenAdultById = <String, bool>{};

    for (final item in rawModules) {
      if (item is! Map<String, dynamic>) {
        throw const FormatException('Invalid guoapp index module entry');
      }
      final id = item['id'];
      if (id is! String || !_moduleIdPattern.hasMatch(id)) {
        throw const FormatException('Invalid guoapp index module id');
      }
      final name = item['name'];
      if (name is! String ||
          name.trim().isEmpty ||
          _controlChars.hasMatch(name)) {
        throw const FormatException('Invalid guoapp index module name');
      }
      final version = item['version'];
      if (version is! String || !_semverPattern.hasMatch(version)) {
        throw const FormatException('Invalid guoapp index module version');
      }
      final rawDesc = item.containsKey('description') ? item['description'] : '';
      if (rawDesc is! String || _descriptionControlChars.hasMatch(rawDesc)) {
        throw const FormatException('Invalid guoapp index module description');
      }
      final api = item['api'];
      if (api is! int || api <= 0) {
        throw const FormatException('Invalid guoapp index module api');
      }
      final adult = item['adult'];
      if (adult is! bool) {
        throw const FormatException('Invalid guoapp index module adult flag');
      }
      final previousAdult = seenAdultById[id];
      if (previousAdult != null && previousAdult != adult) {
        throw const FormatException('Conflicting adult rating for module id');
      }
      seenAdultById[id] = adult;

      final repo = item['repo'];
      final tag = item['tag'];
      if (repo is! String || tag is! String) {
        throw const FormatException('Invalid guoapp index module repo or tag');
      }
      _validateRepoAndTag(repo, tag);

      final shaMap = item['sha256'];
      if (shaMap is! Map<String, dynamic>) {
        throw const FormatException('Missing guoapp index sha256 map');
      }
      final manifestSha = shaMap['manifest.json'];
      final mainJsSha = shaMap['main.js'];
      if (manifestSha is! String ||
          !_sha256Pattern.hasMatch(manifestSha) ||
          mainJsSha is! String ||
          !_sha256Pattern.hasMatch(mainJsSha)) {
        throw const FormatException('Invalid guoapp index dual SHA-256');
      }

      final lang = _parseGuoappLang(item);

      // Skip future unsupported API versions (> 2) while retaining supported slots.
      if (api > 2) continue;

      final candidate = GuoappIndexEntry(
        id: id,
        name: name.trim(),
        version: version,
        description: rawDesc,
        api: api,
        adult: adult,
        lang: lang,
        repo: repo,
        tag: tag,
        manifestSha256: manifestSha,
        mainJsSha256: mainJsSha,
      );

      final existing = selected[id];
      if (existing == null ||
          candidate.api > existing.api ||
          (candidate.api == existing.api &&
              isNewerPluginVersion(candidate.version, existing.version))) {
        selected[id] = candidate;
      }
    }

    return List.unmodifiable(selected.values);
  }
}

@immutable
class GuoappModuleBundle {
  static const String bundleFormat = 'guoapp-bundle-v1';

  final GuoappManifest manifest;
  final String code;
  final String manifestSha256;
  final String mainJsSha256;

  const GuoappModuleBundle({
    required this.manifest,
    required this.code,
    required this.manifestSha256,
    required this.mainJsSha256,
  });

  static bool isEncodedBundle(String raw) {
    final trimmed = raw.trimLeft();
    if (!trimmed.startsWith('{') || !trimmed.contains(bundleFormat)) {
      return false;
    }
    try {
      final decoded = jsonDecode(trimmed);
      return decoded is Map<String, dynamic> &&
          decoded['format'] == bundleFormat;
    } on FormatException {
      return false;
    }
  }

  static GuoappModuleBundle fromRawPair({
    required Uint8List manifestBytes,
    required Uint8List codeBytes,
    String? expectedManifestSha256,
    String? expectedMainJsSha256,
  }) {
    if (manifestBytes.isEmpty || manifestBytes.length > _maxManifestBytes) {
      throw const FormatException('Invalid manifest.json byte length');
    }
    if (codeBytes.isEmpty || codeBytes.length > _maxMainJsBytes) {
      throw const FormatException('Invalid main.js byte length');
    }

    final actualManifestSha = sha256.convert(manifestBytes).toString();
    final actualMainJsSha = sha256.convert(codeBytes).toString();

    if (expectedManifestSha256 != null) {
      if (!_sha256Pattern.hasMatch(expectedManifestSha256) ||
          !_constantTimeEquals(actualManifestSha, expectedManifestSha256)) {
        throw const FormatException('manifest.json SHA-256 verification failed');
      }
    }
    if (expectedMainJsSha256 != null) {
      if (!_sha256Pattern.hasMatch(expectedMainJsSha256) ||
          !_constantTimeEquals(actualMainJsSha, expectedMainJsSha256)) {
        throw const FormatException('main.js SHA-256 verification failed');
      }
    }

    final String manifestRaw;
    final String code;
    try {
      manifestRaw = utf8.decode(manifestBytes);
      code = utf8.decode(codeBytes);
    } on FormatException {
      throw const FormatException('Guoapp module files must be valid UTF-8');
    }
    if (code.trim().isEmpty) {
      throw const FormatException('Guoapp main.js cannot be empty');
    }

    final manifest = GuoappManifest.parse(manifestRaw);
    return GuoappModuleBundle(
      manifest: manifest,
      code: code,
      manifestSha256: actualManifestSha,
      mainJsSha256: actualMainJsSha,
    );
  }

  static GuoappModuleBundle decode(String encoded) {
    final Object? decoded;
    try {
      decoded = jsonDecode(encoded);
    } on FormatException {
      throw const FormatException('Invalid guoapp bundle JSON');
    }
    if (decoded is! Map<String, dynamic> ||
        decoded['format'] != bundleFormat) {
      throw const FormatException('Invalid guoapp bundle format');
    }
    final rawManifest = decoded['manifest'];
    final code = decoded['code'];
    final manifestSha = decoded['manifestSha256'];
    final mainJsSha = decoded['mainJsSha256'];
    if (rawManifest is! Map<String, dynamic> ||
        code is! String ||
        code.trim().isEmpty ||
        manifestSha is! String ||
        !_sha256Pattern.hasMatch(manifestSha) ||
        mainJsSha is! String ||
        !_sha256Pattern.hasMatch(mainJsSha)) {
      throw const FormatException('Malformed guoapp bundle payload');
    }
    final codeBytes = utf8.encode(code);
    if (codeBytes.length > _maxMainJsBytes) {
      throw const FormatException('Guoapp bundle code exceeds size limit');
    }
    final actualMainJsSha = sha256.convert(codeBytes).toString();
    if (!_constantTimeEquals(actualMainJsSha, mainJsSha)) {
      throw const FormatException('Guoapp bundle main.js SHA-256 mismatch');
    }
    final manifest = GuoappManifest.parse(jsonEncode(rawManifest));
    return GuoappModuleBundle(
      manifest: manifest,
      code: code,
      manifestSha256: manifestSha,
      mainJsSha256: mainJsSha,
    );
  }

  String encode() => jsonEncode({
        'format': bundleFormat,
        'manifest': manifest.toJson(),
        'code': code,
        'manifestSha256': manifestSha256,
        'mainJsSha256': mainJsSha256,
      });

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is GuoappModuleBundle &&
          other.manifest == manifest &&
          other.code == code &&
          other.manifestSha256 == manifestSha256 &&
          other.mainJsSha256 == mainJsSha256;

  @override
  int get hashCode =>
      Object.hash(manifest, code, manifestSha256, mainJsSha256);
}

class GuoappKeyCodec {
  static const String prefix = 'g1:';
  static const int maxDecodedBytes = 2048;

  static final _payloadPattern = RegExp(r'^[A-Za-z0-9_-]+$');
  static const _maxEncodedPayloadLength = 2731; // ceil(2048 * 4 / 3)

  static String encode(String raw) {
    if (raw.isEmpty) {
      throw const FormatException('Guoapp logical key cannot be empty');
    }
    final bytes = utf8.encode(raw);
    if (bytes.length > maxDecodedBytes) {
      throw const FormatException('Guoapp logical key exceeds 2048 bytes');
    }
    final encoded = base64Url.encode(bytes).replaceAll('=', '');
    return '$prefix$encoded';
  }

  static String decode(String encoded) {
    if (!encoded.startsWith(prefix)) {
      throw const FormatException('Invalid guoapp logical key prefix');
    }
    final payload = encoded.substring(prefix.length);
    if (payload.isEmpty ||
        payload.length > _maxEncodedPayloadLength ||
        payload.length % 4 == 1 ||
        !_payloadPattern.hasMatch(payload)) {
      throw const FormatException('Invalid guoapp logical key payload');
    }
    final padded = payload + '=' * ((4 - payload.length % 4) % 4);
    final Uint8List bytes;
    try {
      bytes = base64Url.decode(padded);
    } on FormatException {
      throw const FormatException('Invalid guoapp logical key encoding');
    }
    if (bytes.isEmpty || bytes.length > maxDecodedBytes) {
      throw const FormatException('Guoapp logical key exceeds 2048 bytes');
    }
    // Enforce canonical unpadded base64url (rejects non-zero trailing pad bits).
    if (base64Url.encode(bytes).replaceAll('=', '') != payload) {
      throw const FormatException('Non-canonical guoapp logical key');
    }
    try {
      return utf8.decode(bytes);
    } on FormatException {
      throw const FormatException('Invalid UTF-8 in guoapp logical key');
    }
  }
}
