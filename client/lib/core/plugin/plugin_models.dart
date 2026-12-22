import 'dart:convert';

Uri pluginHttpUri(Object? value) {
  final uri = value is String ? Uri.tryParse(value) : null;
  if (uri == null ||
      !['http', 'https'].contains(uri.scheme) ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty) {
    throw const FormatException('Invalid plugin HTTP URL');
  }
  return uri;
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
  static const localRepoUrl = 'local://custom';

  final String id;
  final String name;
  final String version;
  final String type; // video | audio | comic | novel
  final String repoUrl;

  bool get isLocalCustom => repoUrl == localRepoUrl;

  const PluginManifest({
    required this.id,
    required this.name,
    required this.version,
    required this.type,
    this.repoUrl = '',
  });

  factory PluginManifest.fromJson(Map<String, dynamic> json,
      {String repoUrl = ''}) {
    return PluginManifest(
      id: json['id'] as String,
      name: json['name'] as String,
      version: json['version'] as String? ?? '1.0.0',
      type: json['type'] as String? ?? 'video',
      repoUrl: repoUrl.isEmpty ? json['repo_url'] as String? ?? '' : repoUrl,
    );
  }

  factory PluginManifest.video(Map<String, dynamic> json,
      {required String repoUrl}) {
    if (json['type'] != 'video') {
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
    if (json['type'] == 'comic') {
      logicalComicId(json['id']);
    } else if (json['type'] != 'video') {
      throw const FormatException('Unsupported plugin type');
    }
    // Only the host can choose the storage namespace, even for standalone scripts.
    return PluginManifest.fromJson({...json, 'repo_url': repoUrl});
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'version': version,
        'type': type,
        'repo_url': repoUrl,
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

class MediaSearchItem {
  final String mediaId;
  final String title;
  final String cover;
  final String remark;

  const MediaSearchItem({
    required this.mediaId,
    required this.title,
    required this.cover,
    this.remark = '',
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

  const ComicDetail({
    required this.title,
    required this.chapters,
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
    );
  }
}

/// Local image request only. Never serialize this into room or history data.
class ComicPage {
  final int index;
  final String url;
  final Map<String, String> httpHeaders;
  final int? width;
  final int? height;

  Map<String, String> get headers => httpHeaders;

  const ComicPage({
    required this.index,
    required this.url,
    this.httpHeaders = const {},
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
  final String title;
  final String cover;
  final String desc;
  final List<PlayLine> lines;

  const MediaDetail({
    required this.title,
    required this.cover,
    required this.desc,
    required this.lines,
  });

  factory MediaDetail.fromJson(Map<String, dynamic> json) => MediaDetail(
        title: json['title'] as String? ?? '',
        cover: json['cover'] as String? ?? '',
        desc: json['desc'] as String? ?? '',
        lines: ((json['lines'] as List?) ?? const [])
            .map((e) => PlayLine.fromJson(Map<String, dynamic>.from(e as Map)))
            .toList(),
      );

  Map<String, dynamic> toJson() => {
        'title': title,
        'cover': cover,
        'desc': desc,
        'lines': lines.map((line) => line.toJson()).toList(),
      };
}

class PlayStreamSource {
  final String url;
  final String format;
  final Map<String, String> headers;

  const PlayStreamSource({
    required this.url,
    this.format = 'hls',
    this.headers = const {},
  });

  factory PlayStreamSource.fromJson(Map<String, dynamic> json) {
    pluginHttpUri(json['url']);
    return PlayStreamSource(
      url: json['url'] as String,
      format: json['format'] as String? ?? 'hls',
      headers: pluginHeaders(json['headers']),
    );
  }

  Map<String, dynamic> toJson() =>
      {'url': url, 'format': format, 'headers': headers};
}
