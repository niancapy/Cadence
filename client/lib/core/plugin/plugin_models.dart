import 'dart:convert';

import 'package:flutter/foundation.dart' show immutable;

import '../comic/comic_models.dart' show comicId, comicText;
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

class PluginManifest {
  static const builtInDemoId = 'mock_vod_demo';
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
  final List<String> mirrors;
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
        !const {'popular', 'latest', 'search', 'detail', 'pages', 'streams'}
            .containsAll(caps) ||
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

/// Local image request only. Never serialize this into room or history data.
class ComicPage {
  final int index;
  final String url;
  final Map<String, String> httpHeaders;
  final PluginImageTransform? imageTransform;
  final int? width;
  final int? height;

  Map<String, String> get headers => httpHeaders;

  const ComicPage({
    required this.index,
    required this.url,
    this.httpHeaders = const {},
    this.imageTransform,
    this.width,
    this.height,
  });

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
    final url = json['url'];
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
    } else {
      pluginHttpUri(url);
    }
    return ComicPage(
      index: index,
      url: url,
      httpHeaders: Map.unmodifiable(headers),
      imageTransform: json.containsKey('imageTransform')
          ? PluginImageTransform.fromJson(json['imageTransform'])
          : null,
      width: width as int?,
      height: height as int?,
    );
  }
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
    final schemaVersion = rawSchema is int && (rawSchema == 1 || rawSchema == 2)
        ? rawSchema
        : 1;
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
