import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';

import '../../../core/plugin/plugin_http.dart';
import '../../../core/plugin/plugin_image_transform.dart';

/// Keep image requests on the plugin transport, including every redirect.
class PluginNetworkImage extends ImageProvider<NetworkImage>
    implements NetworkImage {
  const PluginNetworkImage(this.url, this.headers, {this.transform});

  @override
  final String url;
  @override
  final Map<String, String> headers;
  final PluginImageTransform? transform;
  @override
  double get scale => 1;
  @override
  WebHtmlElementStrategy get webHtmlElementStrategy =>
      WebHtmlElementStrategy.never;

  @override
  Future<NetworkImage> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(
      NetworkImage key, ImageDecoderCallback decode) {
    if (transform != null) return _PluginImageStream(this);
    final stream = MultiFrameImageStreamCompleter(
        codec: _loadOriginal(decode), scale: scale);
    stream.addEphemeralErrorListener((_, __) {
      PaintingBinding.instance.imageCache.evict(key);
    });
    return stream;
  }

  Future<ui.Codec> _loadOriginal(ImageDecoderCallback decode) async {
    final bytes = await pluginImageBytes(url, headers);
    // The framework callback owns the buffer and any requested resizing.
    return decode(await ui.ImmutableBuffer.fromUint8List(bytes),
        getTargetSize: checkedPluginImageSize);
  }

  @override
  bool operator ==(Object other) =>
      other is PluginNetworkImage &&
      other.url == url &&
      other.transform == transform &&
      mapEquals(other.headers, headers);

  @override
  int get hashCode => Object.hash(
      url,
      transform,
      Object.hashAllUnordered(
          headers.entries.map((e) => Object.hash(e.key, e.value))));
}

/// Choose the frame stream after inspecting the response signature.
class _PluginImageStream extends ImageStreamCompleter {
  _PluginImageStream(this.provider) {
    unawaited(_load());
  }

  final PluginNetworkImage provider;
  ImageStreamCompleter? _stream;
  ImageStreamCompleterHandle? _handle;
  bool _disposed = false;
  late final _listener =
      ImageStreamListener((info, _) => setImage(info), onError: _error);

  Future<void> _load() async {
    try {
      final bytes = await pluginImageBytes(provider.url, provider.headers);
      if (_disposed) return;
      final transform = provider.transform!;
      if (transform.isPixelTransform && !transform.skipsGif(bytes)) {
        final image =
            await decodeAndTransformPluginImage(bytes, transform: transform);
        if (_disposed) {
          image.dispose();
          return;
        }
        _stream = OneFrameImageStreamCompleter(
            SynchronousFuture(ImageInfo(image: image, scale: provider.scale)));
      } else {
        final codec = await pluginImageCodec(bytes, transform: transform);
        if (_disposed) {
          codec.dispose();
          return;
        }
        _stream = MultiFrameImageStreamCompleter(
            codec: SynchronousFuture(codec), scale: provider.scale);
      }
      _handle = _stream!.keepAlive();
      if (hasListeners) _stream!.addListener(_listener);
    } on Exception catch (error, stack) {
      _error(error, stack);
    } on StateError catch (error, stack) {
      _error(error, stack);
    }
  }

  void _error(Object error, StackTrace? stack) {
    if (_disposed) return;
    PaintingBinding.instance.imageCache.evict(provider);
    reportError(exception: error, stack: stack, silent: true);
  }

  // A cached GIF must stop scheduling frames while it is off screen.
  @override
  void addListener(ImageStreamListener listener) {
    if (!hasListeners) _stream?.addListener(_listener);
    super.addListener(listener);
  }

  @override
  void removeListener(ImageStreamListener listener) {
    super.removeListener(listener);
    if (!hasListeners) _stream?.removeListener(_listener);
  }

  @override
  void onDisposed() {
    _disposed = true;
    _handle?.dispose();
    super.onDisposed();
  }
}
