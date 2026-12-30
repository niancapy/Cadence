import 'dart:convert';

import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter/foundation.dart' show immutable;

import '../comic/comic_models.dart'
    show comicId, comicText, validatePageRequest;
import 'plugin_image_transform.dart';
import 'source_preferences.dart';

/// Compares dotted numeric plugin versions (e.g. `1.2.10` > `1.2.2`).
/// Returns `true` strictly when [latest] is newer than [current].
bool isNewerPluginVersion(String latest, String current) {
  final numericVersion = RegExp(r'^\d+(?:\.\d+)*$');
  if (!numericVersion.hasMatch(latest) || !numericVersion.hasMatch(current)) {
    return false;
  }
  final next = latest.split('.');
  final previous = current.split('.');
  for (var i = 0; i < next.length || i < previous.length; i++) {
    final a = i < next.length ? BigInt.parse(next[i]) : BigInt.zero;
    final b = i < previous.length ? BigInt.parse(previous[i]) : BigInt.zero;
    if (a != b) return a > b;
  }
  return false;
}

Uri pluginHttpUri(Object? value, {Uri? base, bool trim = false}) {
  if (value is! String || RegExp(r'[\x00-\x1f\x7f\\]').hasMatch(value)) {
    throw const FormatException('Invalid plugin HTTP URL');
  }
  final raw = trim ? value.trim() : value;
  final uri = base == null ? Uri.tryParse(raw) : base.resolve(raw);
  if (uri == null ||
      RegExp(r'^[^:]+://@|^//@').hasMatch(raw) ||
      !['http', 'https'].contains(uri.scheme) ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty) {
    throw const FormatException('Invalid plugin HTTP URL');
  }
  return uri;
}

Map<String, String> inheritedCoverHeaders(
    String original, String replacement, Map<String, String> headers) {
  return headers.isEmpty || _inheritsCover(original, replacement)
      ? headers
      : const {};
}

bool _inheritsCover(String original, String replacement) =>
    replacement.isEmpty ||
    (original.isNotEmpty &&
        pluginHttpUri(original).origin == pluginHttpUri(replacement).origin);

PluginImageTransform? inheritedCoverTransform(
        String original, String replacement, PluginImageTransform? transform) =>
    transform != null && _inheritsCover(original, replacement)
        ? transform
        : null;

PluginImageTransform? _coverTransform(Map<String, dynamic> json) {
  if (!json.containsKey('coverTransform')) return null;
  if (json['cover'] is! String || (json['cover'] as String).isEmpty) {
    throw const FormatException('Invalid image transform');
  }
  return PluginImageTransform.fromJson(json['coverTransform']);
}

Map<String, String> pluginHeaders(Object? value) {
  if (value == null) return const {};
  if (value is! Map<String, dynamic> ||
      value.keys
          .any((name) => name.isEmpty || name.contains(RegExp(r'[\s:]'))) ||
      value.values.any((v) => v is! String || v.contains(RegExp(r'[\r\n]')))) {
    throw const FormatException('Invalid plugin headers');
  }
  return Map<String, String>.from(value);
}

String logicalEpisodeId(Object? value) {
  if (value is int) return value.toString();
  if (value is! String ||
      value.trim().isEmpty ||
      RegExp(r'https?://|\.m3u8|\.mp4', caseSensitive: false).hasMatch(value)) {
    throw const FormatException('Invalid logical episode ID');
  }
  return value;
}

bool isPluginHttpsUrl(String url) {
  if (RegExp(r'\s').hasMatch(url)) return false;
  try {
    final uri = pluginHttpUri(url);
    return uri.scheme == 'https' && !uri.hasFragment;
  } on FormatException {
    return false;
  }
}

enum PluginFailureCode {
  lockedChapter,
  loginRequired,
  challengeRequired,
  rateLimited,
  emptyCatalog,
  networkError,
  parseError
}

class PluginStructuredError implements Exception {
  final PluginFailureCode code;
  final String? reason;
  const PluginStructuredError(this.code, {this.reason});
}

typedef PageUrlResolver = Future<ComicPage> Function(ComicPage page,
    {CancelToken? cancelToken});

abstract interface class SiteSessionActions {
  Future<void> openSite(PluginManifest manifest);
  Future<void> clearCookies(PluginManifest manifest);
  Future<void> clearImageCache(PluginManifest manifest);
}

class ExtensionIndexEntry {
  final PluginManifest manifest;
  final String scriptUrl;
  const ExtensionIndexEntry._(this.manifest, this.scriptUrl);
  factory ExtensionIndexEntry.fromJson(Map<String, dynamic> json,
      {required String repoUrl}) {
    final path = json['scriptUrl'];
    if (json['schemaVersion'] != 2 ||
        !json.containsKey('sha256') ||
        path is! String ||
        path.isEmpty ||
        path.startsWith('//') ||
        RegExp(r'\s').hasMatch(path)) {
      throw const FormatException('Invalid extension entry');
    }
    final uri = pluginHttpUri(path, base: Uri.parse(repoUrl));
    if (uri.scheme != 'https' || uri.hasFragment) {
      throw const FormatException('Invalid script URL');
    }
    return ExtensionIndexEntry._(
        PluginManifest.validated(json, repoUrl: repoUrl), path);
  }
  Map<String, dynamic> toJson() =>
      {...manifest.toJson(), 'scriptUrl': scriptUrl};
}

String _label(Object? value) {
  if (value is! String || value.trim().isEmpty) {
    throw const FormatException('Expected non-empty string');
  }
  return value;
}

class PluginRateLimitConfig {
  final int permits, periodMs;
  final Map<String, PluginRateLimitConfig> hosts;
  const PluginRateLimitConfig._(this.permits, this.periodMs, this.hosts);
  factory PluginRateLimitConfig.fromJson(Object? json, {bool host = false}) {
    if (json is! Map<String, dynamic> ||
        json.keys.any(
            (k) => !{'permits', 'periodMs', if (!host) 'hosts'}.contains(k))) {
      throw const FormatException('Invalid rate limit');
    }
    final permits = json['permits'], period = json['periodMs'];
    final hosts =
        json.containsKey('hosts') ? json['hosts'] : const <String, dynamic>{};
    if (permits is! int ||
        permits < 1 ||
        period is! int ||
        period < 100 ||
        hosts is! Map<String, dynamic>) {
      throw const FormatException('Invalid rate limit');
    }
    return PluginRateLimitConfig._(
        permits,
        period,
        Map.unmodifiable(hosts.map((key, value) => MapEntry(
            _label(key), PluginRateLimitConfig.fromJson(value, host: true)))));
  }
  Map<String, dynamic> toJson() => {
        'permits': permits,
        'periodMs': periodMs,
        if (hosts.isNotEmpty)
          'hosts': hosts.map((k, v) => MapEntry(k, v.toJson()))
      };
}

class PluginVerificationInfo {
  final String at, stage;
  final String? region;
  const PluginVerificationInfo._(this.at, this.stage, this.region);
  factory PluginVerificationInfo.fromJson(Object? json) {
    if (json is! Map<String, dynamic> ||
        json.keys.any((k) => !const {'at', 'stage', 'region'}.contains(k))) {
      throw const FormatException('Invalid verification');
    }
    final at = _label(json['at']), stage = _label(json['stage']);
    if (!const {'first_image', 'pages', 'detail', 'catalog'}.contains(stage) ||
        !RegExp(r'^\d{4}-(?:0[1-9]|1[0-2])-(?:0[1-9]|[12]\d|3[01])(?:T(?:[01]\d|2[0-3]):[0-5]\d:[0-5]\d(?:\.\d+)?(?:Z|[+-](?:[01]\d|2[0-3]):[0-5]\d))?$')
            .hasMatch(at) ||
        DateTime.tryParse(at.substring(0, 10))
                ?.toIso8601String()
                .substring(0, 10) !=
            at.substring(0, 10)) {
      throw const FormatException('Invalid verification');
    }
    return PluginVerificationInfo._(
        at, stage, json.containsKey('region') ? _label(json['region']) : null);
  }
  Map<String, dynamic> toJson() =>
      {'at': at, 'stage': stage, if (region != null) 'region': region};
}

typedef PluginPreferenceOption = ({String value, String label});

class PluginPreferenceSpec {
  final String key, type, label;
  final String? description;
  final Object? defaultValue;
  final List<PluginPreferenceOption> options;
  const PluginPreferenceSpec._(this.key, this.type, this.label,
      this.description, this.defaultValue, this.options);
  static List<PluginPreferenceSpec> parseAll(Object? rows) {
    if (rows is! List || rows.length > 16) {
      throw const FormatException('Invalid preferences');
    }
    final specs = rows.map(PluginPreferenceSpec.fromJson).toList();
    if (specs.map((s) => s.key).toSet().length != specs.length) {
      throw const FormatException('Duplicate preference');
    }
    return List.unmodifiable(specs);
  }

  factory PluginPreferenceSpec.fromJson(Object? json) {
    if (json is! Map<String, dynamic> ||
        json.keys.any((k) => !const {
              'key',
              'type',
              'label',
              'description',
              'options',
              'defaultValue'
            }.contains(k))) {
      throw const FormatException('Invalid preference');
    }
    final key = _label(json['key']), type = _label(json['type']);
    final rows = json['options'];
    if (key == '_mirror' ||
        !const {'select', 'switch', 'text', 'secret'}.contains(type) ||
        (json.containsKey('description') && json['description'] is! String) ||
        ((type == 'select' || json.containsKey('options')) &&
            (rows is! List || rows.isEmpty))) {
      throw const FormatException('Invalid preference');
    }
    final options = <PluginPreferenceOption>[];
    final values = <String>{};
    if (rows is List) {
      for (final row in rows) {
        if (row is! Map<String, dynamic> ||
            row.length != 2 ||
            row['value'] is! String ||
            !values.add(row['value'])) {
          throw const FormatException('Invalid option');
        }
        options
            .add((value: row['value'] as String, label: _label(row['label'])));
      }
    }
    final spec = PluginPreferenceSpec._(key, type, _label(json['label']),
        json['description'], json['defaultValue'], List.unmodifiable(options));
    if (json.containsKey('defaultValue')) spec.validate(spec.defaultValue);
    return spec;
  }
  void validate(Object? value) {
    if (type == 'switch'
        ? value is! bool
        : value is! String ||
            type == 'select' && !options.any((o) => o.value == value)) {
      throw const FormatException('Invalid preference value');
    }
  }

  Map<String, dynamic> toJson() => {
        'key': key,
        'type': type,
        'label': label,
        if (description != null) 'description': description,
        if (defaultValue != null) 'defaultValue': defaultValue,
        if (options.isNotEmpty)
          'options': [
            for (final o in options) {'value': o.value, 'label': o.label}
          ]
      };
}

class PluginManifest {
  static const localRepoUrl = 'local://custom';

  final String id;
  final String name;
  final String version;
  final String type; // video | audio | comic | novel
  final String repoUrl;
  final int schemaVersion;
  final String lang;
  final bool nsfw;
  final String contentWarning;
  final String baseUrl;
  final String iconUrl;
  final PluginRateLimitConfig? rateLimit;
  final PluginVerificationInfo? verified;
  final List<PluginPreferenceSpec> preferences;
  final List<String> mirrors;

  List<PluginPreferenceSpec> get effectivePreferences {
    if (mirrors.isEmpty) return preferences;
    final urls = {baseUrl, ...mirrors}.where(isPluginHttpsUrl).toList();
    if (urls.isEmpty) return preferences;
    return [
      ...preferences,
      PluginPreferenceSpec._('_mirror', 'select', '镜像', null, urls.first,
          [for (final url in urls) (value: url, label: url)])
    ];
  }

  final List<String> capabilities;
  final String sha256;
  final Map<String, Object?>? origin;
  final String description;
  final String engine; // cadence | guoapp

  String get mediaType => type;
  bool get supportsPopular => capabilities.contains('popular');
  bool get supportsLatest => capabilities.contains('latest');
  bool get isGuoapp => engine == 'guoapp';

  bool get isLocalCustom => repoUrl == localRepoUrl;

  const PluginManifest({
    required this.id,
    required this.name,
    required this.version,
    required this.type,
    this.repoUrl = '',
    this.schemaVersion = 1,
    this.lang = 'all',
    this.nsfw = false,
    this.contentWarning = 'safe',
    this.baseUrl = '',
    this.iconUrl = '',
    this.rateLimit,
    this.verified,
    this.preferences = const [],
    this.mirrors = const [],
    List<String>? capabilities,
    this.sha256 = '',
    this.origin,
    this.description = '',
    this.engine = 'cadence',
  }) : capabilities = capabilities ??
            (type == 'comic'
                ? const ['search', 'detail', 'pages']
                : const ['search', 'detail', 'streams']);

  static String _parseEngine(Object? raw) {
    if (raw == null) return 'cadence';
    if (raw is String && (raw == 'cadence' || raw == 'guoapp')) {
      return raw;
    }
    throw const FormatException('Invalid plugin engine');
  }

  factory PluginManifest.fromJson(Map<String, dynamic> json,
      {String repoUrl = ''}) {
    if (json.containsKey('mediaType') &&
        json.containsKey('type') &&
        json['mediaType'] != json['type']) {
      throw const FormatException('Conflicting plugin type');
    }
    if (json.containsKey('schemaVersion') && json['schemaVersion'] != 1) {
      return PluginManifest.validated(json,
          repoUrl:
              repoUrl.isEmpty ? json['repo_url'] as String? ?? '' : repoUrl);
    }
    final engine = _parseEngine(json['engine']);
    final lang =
        ExtensionLanguageCatalog.tryNormalizeOptionalTag(json['lang']) ?? 'all';
    final rawNsfw = json['nsfw'];
    if (rawNsfw != null && rawNsfw is! bool) {
      throw const FormatException('Invalid plugin nsfw flag');
    }
    final rawWarning = json['contentWarning'];
    if (rawWarning != null &&
        (rawWarning is! String ||
            !const ['safe', 'mixed', 'nsfw'].contains(rawWarning))) {
      throw const FormatException('Invalid plugin contentWarning');
    }
    final nsfw = rawNsfw is bool ? rawNsfw : (rawWarning == 'nsfw');
    if (rawWarning != null && (rawWarning == 'nsfw') != nsfw) {
      throw const FormatException('Conflicting plugin nsfw rating');
    }
    final contentWarning = (rawWarning as String?) ?? (nsfw ? 'nsfw' : 'safe');
    var description = '';
    if (json.containsKey('description') && json['description'] != null) {
      final rawDesc = json['description'];
      if (rawDesc is! String) {
        throw const FormatException('Invalid plugin description');
      }
      final trimmedDesc = rawDesc.trim();
      if (trimmedDesc.isNotEmpty) {
        description = comicText(trimmedDesc);
        if (description.runes.length > 240) {
          throw const FormatException('Plugin description exceeds limit');
        }
      }
    }
    return PluginManifest(
      id: json['id'] as String,
      name: json['name'] as String,
      version: json['version'] as String? ?? '1.0.0',
      type: (json['mediaType'] ?? json['type']) as String? ?? 'video',
      repoUrl: repoUrl.isEmpty ? json['repo_url'] as String? ?? '' : repoUrl,
      lang: lang,
      nsfw: nsfw,
      contentWarning: contentWarning,
      description: description,
      engine: engine,
    );
  }

  factory PluginManifest.video(Map<String, dynamic> json,
      {required String repoUrl}) {
    if ((json['mediaType'] ?? json['type']) != 'video') {
      throw const FormatException('Expected video plugin');
    }
    return PluginManifest.validated(json, repoUrl: repoUrl);
  }

  factory PluginManifest.validated(Map<String, dynamic> json,
      {required String repoUrl}) {
    for (final key in ['id', 'name', 'version']) {
      final value = json[key];
      if (value is! String || value.trim().isEmpty) {
        throw FormatException('Invalid plugin $key');
      }
    }
    final schema =
        json.containsKey('schemaVersion') ? json['schemaVersion'] : 1;
    final type = json['mediaType'] ?? json['type'];
    if (schema is! int ||
        (schema != 1 && schema != 2) ||
        (json.containsKey('mediaType') &&
            json.containsKey('type') &&
            json['mediaType'] != json['type']) ||
        !const ['comic', 'video', 'audio', 'novel'].contains(type)) {
      throw const FormatException('Invalid plugin schema or type');
    }
    if (schema == 1) {
      if (type == 'comic') {
        logicalComicId(json['id']);
      } else if (type != 'video') {
        throw const FormatException('Unsupported plugin type');
      }
      return PluginManifest.fromJson({...json, 'repo_url': repoUrl});
    }

    final id = comicId(json['id']);
    final name = comicText(json['name']);
    final version = json['version'] as String;
    final lang = json['lang'];
    final adult = json['nsfw'];
    final warning = json.containsKey('contentWarning')
        ? json['contentWarning']
        : (adult == true ? 'nsfw' : 'safe');
    final caps = json['capabilities'];
    final origin = json['origin'];
    final mirrors = json.containsKey('mirrors') ? json['mirrors'] : const [];
    final description =
        json.containsKey('description') ? comicText(json['description']) : '';
    final hash = json.containsKey('sha256') ? json['sha256'] : '';
    final engine = _parseEngine(json['engine']);
    final validId = engine == 'guoapp'
        ? RegExp(r'^[a-z0-9][a-z0-9_-]{0,31}$').hasMatch(id)
        : RegExp(r'^[a-zA-Z0-9][a-zA-Z0-9._-]{1,63}$').hasMatch(id);
    if (json['mediaType'] != type ||
        !validId ||
        !RegExp(r'^\d+(?:\.\d+)*$').hasMatch(version) ||
        lang is! String ||
        !RegExp(r'^[A-Za-z]{2,8}(?:-[A-Za-z0-9]{1,8})*$').hasMatch(lang) ||
        adult is! bool ||
        !const ['safe', 'mixed', 'nsfw'].contains(warning) ||
        (warning == 'nsfw') != adult ||
        caps is! List ||
        caps.toSet().length != caps.length ||
        !const {
          'popular',
          'latest',
          'search',
          'detail',
          'pages',
          'streams',
          'lazyPages'
        }.containsAll(caps) ||
        !caps.contains('search') ||
        !caps.contains('detail') ||
        (type == 'comic' && !caps.contains('pages')) ||
        (type == 'video' && !caps.contains('streams')) ||
        mirrors is! List ||
        description.runes.length > 240 ||
        hash is! String ||
        (json.containsKey('sha256') &&
            !RegExp(r'^[0-9a-f]{64}$').hasMatch(hash))) {
      throw const FormatException('Invalid extension manifest');
    }
    if (json.containsKey('origin') &&
        (origin is! Map<String, dynamic> ||
            origin['provider'] != 'keiyoushi' ||
            [
              'pkg',
              'commit',
              'convertedBy',
              if (origin.containsKey('sourceId')) 'sourceId',
              if (origin.containsKey('theme')) 'theme'
            ].any((key) =>
                origin[key] is! String ||
                (origin[key] as String).trim().isEmpty))) {
      throw const FormatException('Invalid extension origin');
    }
    for (final url in [
      if (json.containsKey('baseUrl')) json['baseUrl'],
      ...mirrors
    ]) {
      if (pluginHttpUri(url).hasFragment) {
        throw const FormatException('Invalid extension base URL');
      }
    }
    var icon = '';
    if (json.containsKey('iconUrl')) {
      final path = json['iconUrl'];
      if (path is! String ||
          path.trim().isEmpty ||
          path.startsWith('//') ||
          RegExp(r'[\s\\]|^[^:]+://@').hasMatch(path)) {
        throw const FormatException('Invalid icon');
      }
      final uri = pluginHttpUri(path, base: Uri.parse(repoUrl));
      if (uri.scheme != 'https' || uri.hasFragment) {
        throw const FormatException('Invalid icon');
      }
      icon = uri.toString();
    }
    return PluginManifest(
        id: id,
        name: name,
        version: version,
        type: type,
        repoUrl: repoUrl,
        schemaVersion: schema,
        lang: lang,
        nsfw: adult,
        contentWarning: warning,
        baseUrl: json['baseUrl'] ?? '',
        iconUrl: icon,
        rateLimit: json.containsKey('rateLimit')
            ? PluginRateLimitConfig.fromJson(json['rateLimit'])
            : null,
        verified: json.containsKey('verified')
            ? PluginVerificationInfo.fromJson(json['verified'])
            : null,
        preferences: PluginPreferenceSpec.parseAll(
            json.containsKey('preferences') ? json['preferences'] : const []),
        mirrors: List.unmodifiable(mirrors),
        capabilities: List.unmodifiable(caps),
        sha256: hash,
        origin: origin == null ? null : Map.unmodifiable(origin),
        description: description,
        engine: engine);
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'version': version,
        'type': type,
        'repo_url': repoUrl,
        if (engine != 'cadence') 'engine': engine,
        if (schemaVersion == 1) ...{
          if (lang != 'all') 'lang': lang,
          if (nsfw) 'nsfw': nsfw,
          if (contentWarning != 'safe') 'contentWarning': contentWarning,
          if (description.isNotEmpty) 'description': description,
        },
        if (schemaVersion == 2) ...{
          'schemaVersion': schemaVersion,
          'mediaType': type,
          'lang': lang,
          'nsfw': nsfw,
          'contentWarning': contentWarning,
          'capabilities': capabilities,
          if (rateLimit != null) 'rateLimit': rateLimit!.toJson(),
          if (verified != null) 'verified': verified!.toJson(),
          if (preferences.isNotEmpty)
            'preferences': [for (final spec in preferences) spec.toJson()],
          if (baseUrl.isNotEmpty) 'baseUrl': baseUrl,
          if (iconUrl.isNotEmpty) 'iconUrl': iconUrl,
          if (mirrors.isNotEmpty) 'mirrors': mirrors,
          if (sha256.isNotEmpty) 'sha256': sha256,
          if (origin != null) 'origin': origin,
          if (description.isNotEmpty) 'description': description,
        },
      };
}

class PluginUpdateInfo {
  final PluginManifest current;
  final PluginManifest latest;

  const PluginUpdateInfo({required this.current, required this.latest});

  String get pluginId => current.id;
  String get currentVersion => current.version;
  String get latestVersion => latest.version;
}

class PluginSearchFailure {
  final PluginManifest plugin;
  final Object error;

  const PluginSearchFailure({required this.plugin, required this.error});

  String get pluginId => plugin.id;
}

class PluginSearchResult {
  final List<({PluginManifest plugin, MediaSearchItem item})> items;
  final List<PluginSearchFailure> failures;

  const PluginSearchResult({required this.items, required this.failures});
}

class MediaPageResult {
  final List<MediaSearchItem> items;
  final bool hasNextPage;

  const MediaPageResult({required this.items, required this.hasNextPage});
}

class MediaSearchItem {
  final Map<String, String> coverHeaders;
  final PluginImageTransform? coverTransform;
  final String mediaId;
  final String title;
  final String cover;
  final String remark;

  const MediaSearchItem({
    required this.mediaId,
    required this.title,
    required this.cover,
    this.remark = '',
    this.coverHeaders = const {},
    this.coverTransform,
  });

  factory MediaSearchItem.fromJson(Map<String, dynamic> json) {
    final id = json['mediaId'];
    if (id is! int && (id is! String || id.trim().isEmpty)) {
      throw const FormatException('Invalid media ID');
    }
    return MediaSearchItem(
      mediaId: id.toString(),
      title: json['title'] as String? ?? '',
      cover: json['cover'] as String? ?? '',
      remark: json['remark'] as String? ?? '',
      coverHeaders: Map.unmodifiable(pluginHeaders(json['coverHeaders'])),
      coverTransform: _coverTransform(json),
    );
  }

  Map<String, dynamic> toJson() => {
        'mediaId': mediaId,
        'title': title,
        'cover': cover,
        'remark': remark,
      };
}

String logicalComicId(Object? value) {
  if (value is! String ||
      value.isEmpty ||
      RegExp(r'[\s/\\?#&%]|^(data|file|https?|blob):|\.(png|jpe?g|webp|gif|avif|svg|mp4|m3u8)$',
              caseSensitive: false)
          .hasMatch(value)) {
    throw const FormatException('Invalid logical comic ID');
  }
  return value;
}

class ComicChapter {
  final String chapterId;
  final String title;
  final int index;
  final int? updatedAtMs;

  const ComicChapter({
    required this.chapterId,
    required this.title,
    required this.index,
    this.updatedAtMs,
  });

  static const maxTimestampMs = 8640000000000000;

  factory ComicChapter.fromJson(Map<String, dynamic> json) {
    final updated = json['updated_at_ms'];
    if (json case {'title': String title, 'index': int index}
        when title.trim().isNotEmpty &&
            index >= 0 &&
            (updated == null ||
                (updated is int &&
                    updated >= -maxTimestampMs &&
                    updated <= maxTimestampMs))) {
      return ComicChapter(
        chapterId: logicalComicId(json['chapter_id']),
        title: title,
        index: index,
        updatedAtMs: updated as int?,
      );
    }
    throw const FormatException('Invalid comic chapter');
  }
}

class ComicDetail {
  final String title;
  final String cover;
  final String desc;
  final List<ComicChapter> chapters;
  final String? author;
  final String? status;
  final List<String> tags;
  final Map<String, String> coverHeaders;
  final PluginImageTransform? coverTransform;

  const ComicDetail({
    required this.title,
    required this.chapters,
    this.author,
    this.status,
    this.tags = const [],
    this.coverHeaders = const {},
    this.coverTransform,
    this.cover = '',
    this.desc = '',
  });

  factory ComicDetail.fromJson(Map<String, dynamic> json) {
    final rows = json['chapters'];
    final title = json['title'];
    if (rows is! List ||
        rows.isEmpty ||
        title is! String ||
        title.trim().isEmpty) {
      throw const FormatException('Invalid comic detail');
    }
    final chapters = <ComicChapter>[];
    final ids = <String>{};
    for (final row in rows) {
      if (row is! Map<String, dynamic>) {
        throw const FormatException('Invalid comic chapter');
      }
      final chapter = ComicChapter.fromJson(row);
      if (chapter.index != chapters.length || !ids.add(chapter.chapterId)) {
        throw const FormatException('Invalid comic chapter order or ID');
      }
      chapters.add(chapter);
    }
    return ComicDetail(
      title: title,
      cover: json['cover'] as String? ?? '',
      desc: json['desc'] as String? ?? '',
      chapters: List.unmodifiable(chapters),
      author: json['author'],
      status: json['status'],
      tags: List<String>.unmodifiable(json['tags'] ?? const []),
      coverHeaders: Map.unmodifiable(pluginHeaders(json['coverHeaders'])),
      coverTransform: _coverTransform(json),
    );
  }
}

@immutable
final class PluginArchiveEntry {
  final String name;
  final int offset;
  final int compressedSize;
  final int uncompressedSize;
  final int method;
  final int crc32;
  final int lfhAllowance;

  const PluginArchiveEntry._(this.name, this.offset, this.compressedSize,
      this.uncompressedSize, this.method, this.crc32, this.lfhAllowance);

  static final _unsafe = RegExp(r'[\\\x00-\x1f\x7f-\x9f]|(?:^|/)[a-zA-Z]:');
  static final _image =
      RegExp(r'\.(jpe?g|png|webp|gif|avif|bmp)$', caseSensitive: false);

  factory PluginArchiveEntry.fromJson(Object? raw) {
    const invalid = FormatException('Invalid archive entry');
    if (raw is! Map || raw.length != 7) throw invalid;
    final name = raw['name'];
    final offset = raw['offset'];
    final compressed = raw['compressedSize'];
    final uncompressed = raw['uncompressedSize'];
    final method = raw['method'];
    final crc32 = raw['crc32'];
    final allowance = raw['lfhAllowance'];
    if (name is! String ||
        _unsafe.hasMatch(name) ||
        !_image.hasMatch(name) ||
        name
            .split('/')
            .any((part) => part.isEmpty || part == '.' || part == '..') ||
        offset is! int ||
        offset < 0 ||
        compressed is! int ||
        compressed <= 0 ||
        compressed > maxPluginImageBytes ||
        uncompressed is! int ||
        uncompressed <= 0 ||
        uncompressed > maxPluginImageBytes ||
        method is! int ||
        (method != 0 && method != 8) ||
        crc32 is! int ||
        crc32 < 0 ||
        crc32 > 0xffffffff ||
        allowance is! int ||
        allowance < 30 ||
        allowance > 65536) {
      throw invalid;
    }
    return PluginArchiveEntry._(
        name, offset, compressed, uncompressed, method, crc32, allowance);
  }

  Map<String, dynamic> toJson() => {
        'name': name,
        'offset': offset,
        'compressedSize': compressedSize,
        'uncompressedSize': uncompressedSize,
        'method': method,
        'crc32': crc32,
        'lfhAllowance': lfhAllowance,
      };

  @override
  bool operator ==(Object other) =>
      other is PluginArchiveEntry &&
      name == other.name &&
      offset == other.offset &&
      compressedSize == other.compressedSize &&
      uncompressedSize == other.uncompressedSize &&
      method == other.method &&
      crc32 == other.crc32 &&
      lfhAllowance == other.lfhAllowance;

  @override
  int get hashCode => Object.hash(name, offset, compressedSize,
      uncompressedSize, method, crc32, lfhAllowance);
}

/// Local image request only. Never serialize this into room or history data.
class ComicPage {
  final bool isLazy;
  final String? pageToken, requestMethod, requestBody;

  final int index;
  final String url;
  final Map<String, String> httpHeaders;
  final PluginImageTransform? imageTransform;
  final PluginArchiveEntry? archiveEntry;
  final int? width;
  final int? height;

  Map<String, String> get headers => httpHeaders;

  const ComicPage({
    required this.index,
    required this.url,
    this.isLazy = false,
    this.pageToken,
    this.requestMethod,
    this.requestBody,
    this.httpHeaders = const {},
    this.imageTransform,
    this.archiveEntry,
    this.width,
    this.height,
  });

  factory ComicPage.lazy(
      {required int index,
      required String pageToken,
      String? requestMethod,
      String? requestBody}) {
    validatePageRequest('', true, pageToken, requestMethod, requestBody);
    return ComicPage(
        index: index,
        url: '',
        isLazy: true,
        pageToken: pageToken,
        requestMethod: requestMethod,
        requestBody: requestBody);
  }

  static List<ComicPage> parsePages(Map<String, dynamic> json,
      {required String pluginId}) {
    final rows = json['pages'];
    if (rows is! List || rows.isEmpty) {
      throw const FormatException('Expected non-empty comic pages');
    }
    final pages = <ComicPage>[];
    for (final row in rows) {
      if (row is! Map<String, dynamic> ||
          row['index'] is! int ||
          row['index'] != pages.length) {
        throw const FormatException('Invalid comic page order');
      }
      pages.add(ComicPage.fromJson(row, pluginId: pluginId));
    }
    return List.unmodifiable(pages);
  }

  factory ComicPage.fromJson(Map<String, dynamic> json,
      {required String pluginId}) {
    final url = json['url'] ?? '';
    final lazy = json.containsKey('lazy') ? json['lazy'] : false;
    final token = json['pageToken'],
        method = json['requestMethod'],
        body = json['requestBody'];
    if (lazy is! bool ||
        token != null && token is! String ||
        method != null && method is! String ||
        body != null && body is! String) {
      throw const FormatException('Invalid page request');
    }
    final index = json['index'];
    final width = json['width'];
    final height = json['height'];
    if (url is! String ||
        index is! int ||
        index < 0 ||
        (width != null && (width is! int || width <= 0)) ||
        (height != null && (height is! int || height <= 0)) ||
        (json.containsKey('httpHeaders') && json.containsKey('headers'))) {
      throw const FormatException('Invalid comic page');
    }
    final headers = pluginHeaders(json['httpHeaders'] ?? json['headers']);
    validatePageRequest(url, lazy, token, method, body);
    const prefix = 'data:image/png;base64,';
    if (pluginId == 'mock_comic_demo' && url.startsWith(prefix)) {
      if (headers.isNotEmpty || url.length > 128 * 1024) {
        throw const FormatException('Invalid offline page');
      }
      final bytes = base64Decode(url.substring(prefix.length));
      final data = bytes.buffer.asByteData();
      if (bytes.length < 33 ||
          data.getUint32(0) != 0x89504e47 ||
          data.getUint32(4) != 0x0d0a1a0a ||
          data.getUint32(12) != 0x49484452 ||
          data.getUint32(16) != width ||
          data.getUint32(20) != height ||
          data.getUint32(16) > 2048 ||
          data.getUint32(20) > 2048) {
        throw const FormatException('Invalid offline PNG');
      }
    } else if (url.isNotEmpty) {
      pluginHttpUri(url);
    }
    return ComicPage(
      isLazy: lazy,
      pageToken: token,
      requestMethod: method,
      requestBody: body,
      index: index,
      url: url,
      httpHeaders: Map.unmodifiable(headers),
      imageTransform: json.containsKey('imageTransform')
          ? PluginImageTransform.fromJson(json['imageTransform'])
          : null,
      archiveEntry: json.containsKey('archiveEntry')
          ? PluginArchiveEntry.fromJson(json['archiveEntry'])
          : null,
      width: width as int?,
      height: height as int?,
    );
  }

  Map<String, dynamic> toJson() => {
        'index': index,
        if (url.isNotEmpty) 'url': url,
        if (isLazy) 'lazy': true,
        if (pageToken != null) 'pageToken': pageToken,
        if (requestMethod != null) 'requestMethod': requestMethod,
        if (requestBody != null) 'requestBody': requestBody,
        if (httpHeaders.isNotEmpty) 'httpHeaders': httpHeaders,
        if (archiveEntry != null) 'archiveEntry': archiveEntry!.toJson(),
        if (width != null) 'width': width,
        if (height != null) 'height': height,
      };
}

class EpisodeItem {
  final String epId;
  final String title;

  const EpisodeItem({required this.epId, required this.title});

  factory EpisodeItem.fromJson(Map<String, dynamic> json) => EpisodeItem(
        epId: logicalEpisodeId(json['epId']),
        title: json['title'] as String? ?? '',
      );

  Map<String, dynamic> toJson() => {'epId': epId, 'title': title};
}

class PlayLine {
  final String name;
  final List<EpisodeItem> episodes;

  const PlayLine({required this.name, required this.episodes});

  factory PlayLine.fromJson(Map<String, dynamic> json) => PlayLine(
        name: json['name'] as String? ?? '默认线路',
        episodes: ((json['episodes'] as List?) ?? const [])
            .map((e) =>
                EpisodeItem.fromJson(Map<String, dynamic>.from(e as Map)))
            .toList(),
      );

  Map<String, dynamic> toJson() => {
        'name': name,
        'episodes': episodes.map((e) => e.toJson()).toList(),
      };
}

class MediaDetail {
  static final RegExp _metaControlChars = RegExp(r'[\x00-\x1f\x7f]');

  final String title;
  final String cover;
  final String desc;
  final List<PlayLine> lines;
  final Map<String, String> coverHeaders;
  final PluginImageTransform? coverTransform;
  final String year;
  final List<String> tags;
  final String? status;

  const MediaDetail({
    required this.title,
    required this.cover,
    required this.desc,
    required this.lines,
    this.coverHeaders = const {},
    this.coverTransform,
    this.year = '',
    this.tags = const [],
    this.status,
  });

  static String _parseYear(Object? raw) {
    if (raw == null) return '';
    if (raw is int) {
      if (raw < 0 || raw > 9999) {
        throw const FormatException('Invalid media detail year');
      }
      return raw == 0 ? '' : raw.toString();
    }
    if (raw is! String || _metaControlChars.hasMatch(raw)) {
      throw const FormatException('Invalid media detail year');
    }
    final trimmed = raw.trim();
    if (trimmed.runes.length > 32) {
      throw const FormatException('Invalid media detail year');
    }
    return trimmed;
  }

  static List<String> _parseTags(Object? raw) {
    if (raw == null) return const [];
    if (raw is! List) {
      throw const FormatException('Invalid media detail tags');
    }
    final result = <String>[];
    final seen = <String>{};
    for (final entry in raw) {
      if (entry is! String || _metaControlChars.hasMatch(entry)) {
        throw const FormatException('Invalid media detail tag');
      }
      final trimmed = entry.trim();
      if (trimmed.isEmpty) continue;
      if (trimmed.runes.length > 64) {
        throw const FormatException('Invalid media detail tag');
      }
      if (seen.add(trimmed)) {
        result.add(trimmed);
      }
    }
    return List.unmodifiable(result);
  }

  static String? _parseStatus(Object? raw) {
    if (raw == null) return null;
    if (raw is! String || _metaControlChars.hasMatch(raw)) {
      throw const FormatException('Invalid media detail status');
    }
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    if (trimmed.runes.length > 64) {
      throw const FormatException('Invalid media detail status');
    }
    return trimmed;
  }

  factory MediaDetail.fromJson(Map<String, dynamic> json) => MediaDetail(
        title: json['title'] as String? ?? '',
        cover: json['cover'] as String? ?? '',
        desc: json['desc'] as String? ?? '',
        lines: ((json['lines'] as List?) ?? const [])
            .map((e) => PlayLine.fromJson(Map<String, dynamic>.from(e as Map)))
            .toList(),
        coverHeaders: Map.unmodifiable(pluginHeaders(json['coverHeaders'])),
        coverTransform: _coverTransform(json),
        year: _parseYear(json['year']),
        tags: _parseTags(json['tags']),
        status: _parseStatus(json['status']),
      );

  Map<String, dynamic> toJson() => {
        'title': title,
        'cover': cover,
        'desc': desc,
        'lines': lines.map((line) => line.toJson()).toList(),
        if (year.isNotEmpty) 'year': year,
        if (tags.isNotEmpty) 'tags': tags,
        if (status != null && status!.isNotEmpty) 'status': status,
      };
}

class PlayStreamSource {
  final String url;
  final String format;
  final Map<String, String> headers;

  Map<String, String> get httpHeaders => headers;

  const PlayStreamSource({
    required this.url,
    this.format = 'hls',
    this.headers = const {},
  });

  factory PlayStreamSource.fromJson(Map<String, dynamic> json) {
    if (json.containsKey('headers') && json.containsKey('httpHeaders')) {
      throw const FormatException('Conflicting stream headers');
    }
    pluginHttpUri(json['url']);
    return PlayStreamSource(
      url: json['url'] as String,
      format: json['format'] as String? ?? 'hls',
      headers: pluginHeaders(json['httpHeaders'] ?? json['headers']),
    );
  }

  Map<String, dynamic> toJson() =>
      {'url': url, 'format': format, 'headers': headers};
}

/// Lightweight repository metadata extracted from `index.v2.json` (`repo` object)
/// or synthesized for v1 repositories.
@immutable
class RepoMetadata {
  final String repoUrl;
  final int schemaVersion;
  final String id;
  final String name;
  final String shortName;
  final String website;
  final String iconUrl;
  final String updatedAt;
  final int pluginCount;
  final int lastRefreshedAtMs;
  final String? lastSyncError;
  final String repoFormat; // cadence | guoapp

  const RepoMetadata({
    required this.repoUrl,
    this.schemaVersion = 1,
    this.id = '',
    this.name = '',
    this.shortName = '',
    this.website = '',
    this.iconUrl = '',
    this.updatedAt = '',
    this.pluginCount = 0,
    this.lastRefreshedAtMs = 0,
    this.lastSyncError,
    this.repoFormat = 'cadence',
  });

  bool get isGuoapp => repoFormat == 'guoapp';

  String get displayName {
    if (name.trim().isNotEmpty) return name.trim();
    final uri = Uri.tryParse(repoUrl);
    return (uri != null && uri.host.isNotEmpty) ? uri.host : repoUrl;
  }

  RepoMetadata copyWith({
    int? schemaVersion,
    String? id,
    String? name,
    String? shortName,
    String? website,
    String? iconUrl,
    String? updatedAt,
    int? pluginCount,
    int? lastRefreshedAtMs,
    String? lastSyncError,
    bool clearSyncError = false,
    String? repoFormat,
  }) =>
      RepoMetadata(
        repoUrl: repoUrl,
        schemaVersion: schemaVersion ?? this.schemaVersion,
        id: id ?? this.id,
        name: name ?? this.name,
        shortName: shortName ?? this.shortName,
        website: website ?? this.website,
        iconUrl: iconUrl ?? this.iconUrl,
        updatedAt: updatedAt ?? this.updatedAt,
        pluginCount: pluginCount ?? this.pluginCount,
        lastRefreshedAtMs: lastRefreshedAtMs ?? this.lastRefreshedAtMs,
        lastSyncError:
            clearSyncError ? null : (lastSyncError ?? this.lastSyncError),
        repoFormat: repoFormat ?? this.repoFormat,
      );

  factory RepoMetadata.fromJson(Map<String, dynamic> json, {String? repoUrl}) {
    final resolvedRepoUrl = repoUrl ??
        (json['repoUrl'] as String?) ??
        (json['repo_url'] as String?) ??
        '';
    final rawSchema = json['schemaVersion'] ?? json['schema_version'];
    final schemaVersion =
        rawSchema is int && (rawSchema == 1 || rawSchema == 2) ? rawSchema : 1;
    final rawCount = json['pluginCount'] ?? json['plugin_count'];
    final rawRefreshed =
        json['lastRefreshedAtMs'] ?? json['last_refreshed_at_ms'];
    final rawFormat = json['repoFormat'] ?? json['repo_format'];
    final repoFormat =
        rawFormat is String && (rawFormat == 'cadence' || rawFormat == 'guoapp')
            ? rawFormat
            : 'cadence';
    return RepoMetadata(
      repoUrl: resolvedRepoUrl,
      schemaVersion: schemaVersion,
      id: json['id'] is String ? json['id'] as String : '',
      name: json['name'] is String ? json['name'] as String : '',
      shortName: json['shortName'] is String
          ? json['shortName'] as String
          : (json['short_name'] is String ? json['short_name'] as String : ''),
      website: json['website'] is String ? json['website'] as String : '',
      iconUrl: json['iconUrl'] is String
          ? json['iconUrl'] as String
          : (json['icon_url'] is String ? json['icon_url'] as String : ''),
      updatedAt: json['updatedAt'] is String
          ? json['updatedAt'] as String
          : (json['updated_at'] is String ? json['updated_at'] as String : ''),
      pluginCount: rawCount is num ? rawCount.toInt() : 0,
      lastRefreshedAtMs: rawRefreshed is num ? rawRefreshed.toInt() : 0,
      lastSyncError: json['lastSyncError'] is String
          ? json['lastSyncError'] as String
          : (json['last_sync_error'] is String
              ? json['last_sync_error'] as String
              : null),
      repoFormat: repoFormat,
    );
  }

  Map<String, dynamic> toJson() => {
        'repoUrl': repoUrl,
        'schemaVersion': schemaVersion,
        'id': id,
        'name': name,
        'shortName': shortName,
        'website': website,
        'iconUrl': iconUrl,
        'updatedAt': updatedAt,
        'pluginCount': pluginCount,
        'lastRefreshedAtMs': lastRefreshedAtMs,
        if (lastSyncError != null) 'lastSyncError': lastSyncError,
        if (repoFormat != 'cadence') 'repoFormat': repoFormat,
      };
}

enum ExtensionActionPhase {
  idle,
  queued,
  downloading,
  verifying,
  succeeded,
  failed,
}

/// Per-extension inline install / update / uninstall progress state.
@immutable
class ExtensionActionState {
  final ExtensionActionPhase phase;
  final String? errorMessage;

  const ExtensionActionState({
    this.phase = ExtensionActionPhase.idle,
    this.errorMessage,
  });

  static const idle = ExtensionActionState();

  bool get isBusy =>
      phase == ExtensionActionPhase.queued ||
      phase == ExtensionActionPhase.downloading ||
      phase == ExtensionActionPhase.verifying;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ExtensionActionState &&
          other.phase == phase &&
          other.errorMessage == errorMessage;

  @override
  int get hashCode => Object.hash(phase, errorMessage);
}

/// Summary returned by [PluginHubController.updateAllAvailable].
@immutable
class BatchUpdateResult {
  final List<PluginManifest> updated;
  final Map<String, String> failed;
  final int skippedCount;

  const BatchUpdateResult({
    this.updated = const [],
    this.failed = const {},
    this.skippedCount = 0,
  });

  bool get hasFailures => failed.isNotEmpty;
}
