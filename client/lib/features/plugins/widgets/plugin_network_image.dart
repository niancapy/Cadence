import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';

import '../../../core/plugin/plugin_http.dart';

/// Keep image requests on the plugin transport, including every redirect.
class PluginNetworkImage extends ImageProvider<NetworkImage>
    implements NetworkImage {
  const PluginNetworkImage(this.url, this.headers);

  @override
  final String url;
  @override
  final Map<String, String> headers;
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
          NetworkImage key, ImageDecoderCallback decode) =>
      MultiFrameImageStreamCompleter(codec: _load(decode), scale: scale);

  Future<ui.Codec> _load(ImageDecoderCallback decode) async {
    try {
      final bytes = await pluginImageBytes(url, headers);
      return await decode(await ui.ImmutableBuffer.fromUint8List(bytes));
    } catch (_) {
      PaintingBinding.instance.imageCache.evict(this);
      rethrow;
    }
  }

  @override
  bool operator ==(Object other) =>
      other is PluginNetworkImage &&
      other.url == url &&
      mapEquals(other.headers, headers);

  @override
  int get hashCode => url.hashCode;
}
