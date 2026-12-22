import 'dart:async';
import 'dart:convert';
import 'dart:ui' as ui;

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../plugin/plugin_models.dart' show pluginHeaders, pluginHttpUri;
import 'comic_models.dart';

typedef ComicImageLoader = Future<ui.Image> Function(ComicPageSource page);

/// A window of the visible spread and one page on either side. The chapter's
/// immutable page objects scope requests to their original URL and headers.
class ComicImagePreloader extends ChangeNotifier {
  final ComicImageLoader? _load;
  CancelToken _requests = CancelToken();
  ComicImagePreloader({ComicImageLoader? load}) : _load = load;

  static const _maxPixels = 16 * 1024 * 1024;
  static const _png = 'data:image/png;base64,';

  Future<ui.Image> _decode(ComicPageSource page) async {
    final Uint8List bytes;
    if (page.url.startsWith(_png)) {
      if (page.httpHeaders.isNotEmpty || page.url.length > 128 * 1024) {
        throw const FormatException('离线漫画图片无效');
      }
      bytes = base64Decode(page.url.substring(_png.length));
    } else {
      final dio = Dio();
      try {
        final response = await dio.getUri<List<int>>(pluginHttpUri(page.url),
            cancelToken: _requests,
            options: Options(
                responseType: ResponseType.bytes,
                followRedirects: false,
                headers: pluginHeaders(page.httpHeaders),
                receiveTimeout: const Duration(seconds: 15)));
        bytes = Uint8List.fromList(response.data!);
      } finally {
        dio.close();
      }
    }
    final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    try {
      final descriptor = await ui.ImageDescriptor.encoded(buffer);
      try {
        if (descriptor.width * descriptor.height > _maxPixels) {
          throw const FormatException('漫画图片尺寸超限');
        }
        final codec = await descriptor.instantiateCodec();
        try {
          return (await codec.getNextFrame()).image;
        } finally {
          codec.dispose();
        }
      } finally {
        descriptor.dispose();
      }
    } finally {
      buffer.dispose();
    }
  }

  final _images = <ComicPageSource, ui.Image>{};
  final _errors = <ComicPageSource, Type>{};
  final _pending = <ComicPageSource>{};
  Set<ComicPageSource> _window = {};
  List<ComicPageSource> _visible = [];

  ui.Image? image(ComicPageSource page) => _images[page];
  Type? error(ComicPageSource page) => _errors[page];

  void show(List<ComicPageSource> pages, List<int> visible) {
    _visible = [for (final index in visible) pages[index]];
    _window = {
      ..._visible,
      if (visible.last + 1 < pages.length) pages[visible.last + 1],
      if (visible.first > 0) pages[visible.first - 1]
    };
    _images.removeWhere((page, image) {
      if (_window.contains(page)) return false;
      image.dispose();
      return true;
    });
    _errors.removeWhere((page, _) => !_window.contains(page));
    _pump();
  }

  void retry(ComicPageSource page) {
    _errors.remove(page);
    _pump();
  }

  void _pump() {
    for (final page in _window) {
      if (_images.containsKey(page) ||
          _errors.containsKey(page) ||
          _pending.contains(page)) {
        continue;
      }
      if (!_visible.contains(page) && _pending.any(_window.contains)) return;
      _pending.add(page);
      unawaited(_fetch(page));
    }
  }

  Future<void> _fetch(ComicPageSource page) async {
    try {
      final image = await (_load ?? _decode)(page);
      if (_window.contains(page)) {
        _images[page] = image;
      } else {
        image.dispose();
      }
    } on Exception catch (error) {
      if (_window.contains(page)) _errors[page] = error.runtimeType;
    } on StateError catch (error) {
      if (_window.contains(page)) _errors[page] = error.runtimeType;
    } finally {
      _pending.remove(page);
      if (_window.contains(page)) {
        notifyListeners();
        _pump();
      }
    }
  }

  void invalidate() {
    _window.clear();
    _visible = [];
    _requests.cancel();
    _requests = CancelToken();
    _errors.clear();
    for (final image in _images.values) {
      image.dispose();
    }
    _images.clear();
  }

  @override
  void dispose() {
    invalidate();
    super.dispose();
  }
}
