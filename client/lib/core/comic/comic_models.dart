import 'dart:convert';
import 'dart:ui';

import 'package:flutter/foundation.dart';

import '../plugin/plugin_image_transform.dart';
import '../plugin/plugin_models.dart' show PluginArchiveEntry;

typedef ComicBookKey = ({String repoUrl, String pluginId, String mediaId});
typedef ComicChapterPagesLoader = Future<List<ComicPageSource>> Function(
    ComicMedia media);

enum ComicLayout { strip, rightToLeft, leftToRight, spread }

enum ComicFit { width, height, contain, original }

enum ComicPaperPreset { followTheme, pureWhite, warmSepia, pureBlack }

enum ComicPageLoadPhase { idle, queued, downloading, decoding, ready, error }

@immutable
class ComicPageLoadState {
  final ComicPageLoadPhase phase;
  final double? progress;
  final int attempt;
  final String? errorMessage;

  const ComicPageLoadState({
    this.phase = ComicPageLoadPhase.idle,
    this.progress,
    this.attempt = 0,
    this.errorMessage,
  });

  bool get isLoading =>
      phase == ComicPageLoadPhase.queued ||
      phase == ComicPageLoadPhase.downloading ||
      phase == ComicPageLoadPhase.decoding;
  bool get isReady => phase == ComicPageLoadPhase.ready;
  bool get isError => phase == ComicPageLoadPhase.error;
}

enum ComicNextChapterPrefetchState { idle, loading, ready, failed }

class ComicPreferences {
  static const List<int> supportedPreloadAheadPages = [2, 4, 6];
  final ComicLayout layout;
  final ComicFit fit;
  final bool singleCover;
  final bool showCornerPageBadge;
  final ComicPaperPreset paperTheme;
  final int preloadAheadPages;
  final bool prefetchNextChapter;

  const ComicPreferences(
      {this.layout = ComicLayout.strip,
      this.fit = ComicFit.width,
      this.singleCover = false,
      this.showCornerPageBadge = true,
      this.paperTheme = ComicPaperPreset.followTheme,
      this.preloadAheadPages = 4,
      this.prefetchNextChapter = true});

  ComicPreferences copyWith({
    ComicLayout? layout,
    ComicFit? fit,
    bool? singleCover,
    bool? showCornerPageBadge,
    ComicPaperPreset? paperTheme,
    int? preloadAheadPages,
    bool? prefetchNextChapter,
  }) =>
      ComicPreferences(
        layout: layout ?? this.layout,
        fit: fit ?? this.fit,
        singleCover: singleCover ?? this.singleCover,
        showCornerPageBadge: showCornerPageBadge ?? this.showCornerPageBadge,
        paperTheme: paperTheme ?? this.paperTheme,
        preloadAheadPages: preloadAheadPages ?? this.preloadAheadPages,
        prefetchNextChapter: prefetchNextChapter ?? this.prefetchNextChapter,
      );

  int spreadIndex(int page) =>
      layout != ComicLayout.spread ? page : (page + (singleCover ? 1 : 0)) ~/ 2;

  List<int> visiblePages(int page, int count) {
    RangeError.checkValueInInterval(page, 0, count - 1);
    if (layout != ComicLayout.spread || (singleCover && page == 0)) {
      return [page];
    }
    final first = spreadIndex(page) * 2 - (singleCover ? 1 : 0);
    return [first, if (first + 1 < count) first + 1];
  }
}

void validatePageRequest(
    String url, bool isLazy, String? token, String? method, String? body) {
  if ((!isLazy && url.isEmpty) ||
      (isLazy && (token == null || token.trim().isEmpty)) ||
      (token != null &&
          (token.length > 2048 ||
              RegExp(r'[\x00-\x1f\x7f-\x9f]').hasMatch(token))) ||
      (method != null && method != 'GET' && method != 'POST') ||
      (body != null && utf8.encode(body).length > 16 * 1024)) {
    throw const FormatException('Invalid page request');
  }
}

class ComicPageSource {
  final bool isLazy;
  final String? pageToken, requestMethod, requestBody;

  final int index;
  final String url;
  final Map<String, String> httpHeaders;
  final PluginImageTransform? imageTransform;
  final PluginArchiveEntry? archiveEntry;
  final int? width;
  final int? height;

  ComicPageSource(
      {required this.index,
      this.url = "",
      this.isLazy = false,
      this.pageToken,
      this.requestMethod,
      this.requestBody,
      Map<String, String> httpHeaders = const {},
      this.imageTransform,
      this.archiveEntry,
      this.width,
      this.height})
      : httpHeaders = Map.unmodifiable(httpHeaders) {
    validatePageRequest(url, isLazy, pageToken, requestMethod, requestBody);
    if (url.isNotEmpty && !url.startsWith('data:image/png;base64,')) {
      final uri = Uri.tryParse(url);
      if (uri == null ||
          !const {'https', 'http'}.contains(uri.scheme) ||
          uri.host.isEmpty ||
          uri.userInfo.isNotEmpty ||
          RegExp(r'[\x00-\x1f\x7f\\]').hasMatch(url)) {
        throw const FormatException('Invalid page URL');
      }
    }
  }
}

String comicId(Object? value) {
  if (value is! String ||
      !RegExp(r'^[\p{L}\p{N}_][\p{L}\p{N}_.:-]*$', unicode: true)
          .hasMatch(value) ||
      _unsafeComicKey.hasMatch(value) ||
      _mediaFile.hasMatch(value)) {
    throw const FormatException('漫画标识无效');
  }
  return value;
}

final _mediaFile = RegExp(
    r'\.(jpe?g|png|gif|webp|avif|bmp|svg|mp4|m3u8|webm|html?)\b',
    caseSensitive: false);

final _repoIndex =
    RegExp(r'^https://(?:[^/@:?#\s\u0085\\\[\]%]+|\[[0-9A-Fa-f:.]+\])'
        r'(?::[0-9]+)?/[^?#\s\u0085\\]*\.json$');
final _invalidRepoPath = RegExp(r'/\.{1,2}/|%(?!20|[89a-fA-F][a-fA-F0-9])');

final _plainTextExclusions =
    RegExp(r'//|\\|www\.|<script', caseSensitive: false);

const _uriScheme = r'(?:data|javascript|file|blob|https?|wss?):';
const _unsafeText = r'[\x00-\x1f\x7f-\x9f\u2028\u2029]|<[^>]*>|'
    r'(?:^|[^a-z0-9_])(?:(?:sig|signature|token|expires|x-amz-(?:signature|credential|security-token|expires)|'
    r'x-goog-(?:signature|credential|expires)|access[_-]token|api[_-]key)\s*=|'
    r'(?:authorization|cookie|referer|user-agent|headers|x-api-key|x-auth-token|x-token|api-key|x-access-token)\s*[:：])';

// Colons and dots separate namespaces inside a key.
final _unsafeComicKey =
    RegExp('^$_uriScheme|$_unsafeText|' r'www\.', caseSensitive: false);

final unsafeRoomText = RegExp(
    '$_unsafeText|://|(?:^|[^a-z0-9_+-])(?:$_uriScheme|'
    r'(?:www\.|//)\S)',
    caseSensitive: false);

String comicDisplayName(Object? raw) {
  final name = raw is String ? raw.trim() : '';
  return name.isEmpty ||
          name.contains(RegExp(r'[/\r\n]')) ||
          unsafeRoomText.hasMatch(name) ||
          _plainTextExclusions.hasMatch(name)
      ? '伙伴'
      : name;
}

String comicText(Object? value) {
  if (value is! String ||
      unsafeRoomText.hasMatch(value) ||
      _mediaFile.hasMatch(value) ||
      _plainTextExclusions.hasMatch(value)) {
    throw const FormatException('漫画文本中不能包含链接');
  }
  return value;
}

// Legacy display fields can contain angle brackets. Never repair identifiers.
String storedDisplayText(String value) {
  if (unsafeRoomText.hasMatch(value)) {
    value = value.replaceAll('<', '＜').replaceAll('>', '＞');
  }
  try {
    return comicText(value);
  } on FormatException {
    return '';
  }
}

double comicRatio(Object? value) {
  if (value is! num || !value.isFinite || value < 0 || value > 1) {
    throw const FormatException('漫画坐标超出范围');
  }
  return value.toDouble();
}

int comicIndex(Object? value) {
  if (value is! int || value < 0) throw const FormatException('漫画序号无效');
  return value;
}

class ComicPosition {
  final String chapterId;
  final int pageIndex;
  final double viewportRatio;

  ComicPosition(this.chapterId, this.pageIndex, [this.viewportRatio = 0]) {
    comicId(chapterId);
    comicIndex(pageIndex);
    comicRatio(viewportRatio);
  }

  factory ComicPosition.fromJson(Map<String, dynamic> json) => ComicPosition(
      comicId(json['chapter_id']),
      comicIndex(json['page_index']),
      comicRatio(json['viewport_ratio']));

  Map<String, dynamic> toJson() => {
        'chapter_id': chapterId,
        'page_index': pageIndex,
        'viewport_ratio': viewportRatio,
      };

  /// Image bounds and scroll offset use the same content coordinate system.
  factory ComicPosition.strip(String chapterId, List<Rect> images,
      {required double scrollOffset, double hudHeight = 0}) {
    final top = scrollOffset + hudHeight;
    final index = images.indexWhere((r) => r.bottom > top);
    if (index < 0) return ComicPosition(chapterId, images.length - 1, 1);
    final image = images[index];
    return ComicPosition(
        chapterId, index, ((top - image.top) / image.height).clamp(0.0, 1.0));
  }

  double scrollOffset(Rect image,
          {required double maxScrollExtent, double hudHeight = 0}) =>
      (image.top + viewportRatio * image.height - hudHeight)
          .clamp(0.0, maxScrollExtent);

  @override
  bool operator ==(Object other) =>
      other is ComicPosition &&
      chapterId == other.chapterId &&
      pageIndex == other.pageIndex &&
      viewportRatio == other.viewportRatio;
  @override
  int get hashCode => Object.hash(chapterId, pageIndex, viewportRatio);
}

class ComicMedia {
  final ComicBookKey book;
  final ComicPosition position;
  final String title;
  final String chapterTitle;
  final bool _usesComicId;

  ComicMedia(
      {required this.book,
      required this.position,
      this.title = '',
      this.chapterTitle = ''})
      : _usesComicId = false {
    _validate();
  }

  ComicMedia._(this.book, this.position, this.title, this.chapterTitle,
      this._usesComicId) {
    _validate();
  }

  void _validate() {
    comicId(book.pluginId);
    comicId(book.mediaId);
    final repo = book.repoUrl;
    if (repo != 'local://custom') {
      // Uri.parse normalizes dot segments and empty userinfo.
      if (!_repoIndex.hasMatch(repo) || _invalidRepoPath.hasMatch(repo)) {
        throw const FormatException('漫画仓库地址无效');
      }
      final Uri? uri;
      try {
        uri = Uri.tryParse(repo);
      } on RangeError {
        // An overfull compressed IPv6 host can overflow Dart's address buffer.
        throw const FormatException('漫画仓库地址无效');
      }
      if (uri == null || uri.port > 65535 || _mediaFile.hasMatch(uri.path)) {
        throw const FormatException('漫画仓库地址无效');
      }
    }
    comicText(title);
    comicText(chapterTitle);
  }

  bool sameChapter(ComicMedia other) =>
      other.book == book && other.position.chapterId == position.chapterId;

  ComicMedia at(ComicPosition next) {
    if (next.chapterId != position.chapterId) {
      throw const FormatException('漫画话号不匹配');
    }
    return ComicMedia._(book, next, title, chapterTitle, _usesComicId);
  }

  factory ComicMedia.fromStorage(Map<String, dynamic> json) =>
      ComicMedia.fromJson({
        ...json,
        for (final field in ['title', 'chapter_title'])
          if (json[field] is String) field: storedDisplayText(json[field]),
      });

  factory ComicMedia.fromJson(Map<String, dynamic> json) {
    const fields = {
      'media_type',
      'plugin_id',
      'repo_url',
      'media_id',
      'comic_id',
      'chapter_id',
      'page_index',
      'viewport_ratio',
      'title',
      'chapter_title'
    };
    if (json['media_type'] != 'comic' ||
        json.containsKey('media_id') == json.containsKey('comic_id') ||
        json['repo_url'] is! String ||
        json.keys.any((key) => !fields.contains(key) || json[key] == null)) {
      throw const FormatException('漫画媒体字段无效');
    }
    return ComicMedia._(
        (
          repoUrl: json['repo_url'] as String,
          pluginId: comicId(json['plugin_id']),
          mediaId: comicId(json['media_id'] ?? json['comic_id'])
        ),
        ComicPosition(
            comicId(json['chapter_id']),
            comicIndex(json['page_index'] ?? 0),
            comicRatio(json['viewport_ratio'] ?? 0)),
        comicText(json['title'] ?? ''),
        comicText(json['chapter_title'] ?? ''),
        json.containsKey('comic_id'));
  }

  Map<String, dynamic> toJson() => {
        'media_type': 'comic',
        'plugin_id': book.pluginId,
        'repo_url': book.repoUrl,
        (_usesComicId ? 'comic_id' : 'media_id'): book.mediaId,
        ...position.toJson(),
        if (title.isNotEmpty) 'title': title,
        if (chapterTitle.isNotEmpty) 'chapter_title': chapterTitle,
      };
}
