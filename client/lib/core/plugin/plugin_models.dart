class PluginManifest {
  final String id;
  final String name;
  final String version;
  final String type; // video | audio | comic | novel
  final String repoUrl;

  const PluginManifest({
    required this.id,
    required this.name,
    required this.version,
    required this.type,
    this.repoUrl = '',
  });

  factory PluginManifest.fromJson(Map<String, dynamic> json, {String repoUrl = ''}) {
    return PluginManifest(
      id: json['id'] as String,
      name: json['name'] as String,
      version: json['version'] as String? ?? '1.0.0',
      type: json['type'] as String? ?? 'video',
      repoUrl: repoUrl,
    );
  }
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

  factory MediaSearchItem.fromJson(Map<String, dynamic> json) => MediaSearchItem(
        mediaId: json['mediaId'].toString(),
        title: json['title'] as String? ?? '',
        cover: json['cover'] as String? ?? '',
        remark: json['remark'] as String? ?? '',
      );
}

class EpisodeItem {
  final String epId;
  final String title;

  const EpisodeItem({required this.epId, required this.title});

  factory EpisodeItem.fromJson(Map<String, dynamic> json) => EpisodeItem(
        epId: json['epId'].toString(),
        title: json['title'] as String? ?? '',
      );
}

class PlayLine {
  final String name;
  final List<EpisodeItem> episodes;

  const PlayLine({required this.name, required this.episodes});

  factory PlayLine.fromJson(Map<String, dynamic> json) => PlayLine(
        name: json['name'] as String? ?? '默认线路',
        episodes: ((json['episodes'] as List?) ?? const [])
            .map((e) => EpisodeItem.fromJson(Map<String, dynamic>.from(e as Map)))
            .toList(),
      );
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
    final rawHeaders = (json['headers'] as Map?) ?? const {};
    return PlayStreamSource(
      url: json['url'] as String,
      format: json['format'] as String? ?? 'hls',
      headers: rawHeaders.map((k, v) => MapEntry(k.toString(), v.toString())),
    );
  }
}
