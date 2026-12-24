import 'dart:async';
import 'dart:convert';
import 'dart:ui' as ui;

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';

import '../plugin/plugin_http.dart';
import '../plugin/plugin_image_transform.dart';
import 'comic_models.dart';

typedef ComicImageLoader = Future<ui.Image> Function(ComicPageSource page);

/// A window of the visible spread and one page on either side. The chapter's
/// immutable page objects scope requests to their original URL and headers.
class ComicImagePreloader extends ChangeNotifier {
  final ComicImageLoader? _load;
  CancelToken _requests = CancelToken();
  ComicImagePreloader({ComicImageLoader? load}) : _load = load;

  static const _png = 'data:image/png;base64,';

  Future<ui.Image> _decode(ComicPageSource page) async {
    final Uint8List bytes;
    if (page.url.startsWith(_png)) {
      if (page.httpHeaders.isNotEmpty || page.url.length > 128 * 1024) {
        throw const FormatException('离线漫画图片无效');
      }
      bytes = base64Decode(page.url.substring(_png.length));
    } else {
      bytes = await pluginImageBytes(page.url, page.httpHeaders,
          cancelToken: _requests);
    }
    if (page.imageTransform?.skipsGif(bytes) == true) {
      final codec = await pluginImageCodec(bytes);
      if (!_window.contains(page)) {
        codec.dispose();
        throw StateError('Image no longer requested');
      }
      return _playGif(page, codec);
    }
    return decodeAndTransformPluginImage(bytes, transform: page.imageTransform);
  }

  final _animations = <ComicPageSource, VoidCallback>{};

  Future<ui.Image> _playGif(ComicPageSource page, ui.Codec codec) {
    final first = Completer<ui.Image>();
    final stream = MultiFrameImageStreamCompleter(
        codec: SynchronousFuture(codec), scale: 1);
    final listener = ImageStreamListener((info, _) {
      if (!first.isCompleted) {
        first.complete(info.image);
      } else {
        _images[page]!.dispose();
        _images[page] = info.image;
        notifyListeners();
      }
    }, onError: (error, stack) {
      _animations.remove(page)!();
      if (_images.remove(page) case final image?) {
        image.dispose();
        _errors[page] = error.runtimeType;
        notifyListeners();
      }
    });
    _animations[page] = () {
      stream.removeListener(listener);
      if (!first.isCompleted) {
        first.completeError(const FormatException('Image transform failed'));
      }
    };
    stream.addListener(listener);
    return first.future;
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
    _animations.removeWhere((page, stop) {
      if (_window.contains(page)) return false;
      stop();
      return true;
    });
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
    for (final stop in _animations.values) {
      stop();
    }
    _animations.clear();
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
