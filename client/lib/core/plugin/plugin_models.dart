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
    for (final key in ['id', 'name', 'version']) {
      final value = json[key];
      if (value is! String || value.trim().isEmpty) {
        throw FormatException('Invalid plugin $key');
      }
    }
    if (json['type'] != 'video') {
      throw const FormatException('Expected video plugin');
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
