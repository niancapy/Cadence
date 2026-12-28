import 'dart:convert';
import 'dart:isolate';
import 'dart:math' show min;
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart' show sha256;
import 'package:flutter/foundation.dart';

import 'plugin_crypto.dart';

const maxPluginImageBytes = 16 * 1024 * 1024;
const _invalid = FormatException('Invalid image transform');
const _failed = FormatException('Image transform failed');

/// A single local operation. Never include its parameters in diagnostics.
@immutable
final class PluginImageTransform {
  final Map<String, dynamic> _params;
  final List<int> _mapping;
  final List<(int, int, int)> _strips;

  const PluginImageTransform._(this._params, this._mapping, this._strips);

  String get type => _params['type'];
  bool get isPixelTransform => type != 'aesDecrypt' && type != 'xorBytes';

  bool skipsGif(Uint8List bytes) =>
      isPixelTransform &&
      _params['skipGif'] != false &&
      bytes.length >= 3 &&
      bytes[0] == 0x47 &&
      bytes[1] == 0x49 &&
      bytes[2] == 0x46;

  factory PluginImageTransform.fromJson(Object? json) {
    if (json is! Map<String, dynamic> ||
        json.length > 11 ||
        json.values.contains(null)) {
      throw _invalid;
    }
    final params = Map<String, dynamic>.of(json);
    var mapping = const <int>[];
    final strips = <(int, int, int)>[];

    void fields(Set<String> allowed) {
      if (params.keys.any((k) => k != 'type' && !allowed.contains(k))) {
        throw _invalid;
      }
    }

    int positive(String field, {int min = 1, int? max}) {
      final value = params[field];
      if (value is! int || value < min || (max != null && value > max)) {
        throw _invalid;
      }
      return value;
    }

    try {
      switch (params['type']) {
        case 'aesDecrypt':
          fields(const {
            'cipher',
            'key',
            'keyEncoding',
            'iv',
            'ivEncoding',
            'prependedIvLength',
            'padding',
            'aad',
            'aadEncoding',
            'outputFormat',
            'maxBytes'
          });
          if (params.containsKey('maxBytes')) {
            positive('maxBytes', max: maxPluginImageBytes);
          }
          final mode = params['cipher'];
          final blocks = mode == 'CBC' || mode == 'ECB';
          final gcm = mode == 'GCM';
          if (!blocks && !gcm && mode != 'CTR') throw _invalid;
          final padding = params['padding'] ?? (blocks ? 'pkcs7' : 'none');
          if ((padding != 'none' && !(blocks && padding == 'pkcs7')) ||
              !const ['raw', 'dataUri']
                  .contains(params['outputFormat'] ?? 'raw') ||
              !const [16, 24, 32]
                  .contains(cryptoFieldBytes(params, 'key', 32).length)) {
            throw _invalid;
          }
          final prefix = params['prependedIvLength'];
          final size = gcm ? 12 : 16;
          if (mode == 'ECB' || prefix != null) {
            if (params.containsKey('iv') ||
                params.containsKey('ivEncoding') ||
                (prefix != null &&
                    (mode == 'ECB' || prefix is! int || prefix != size))) {
              throw _invalid;
            }
          } else if (cryptoFieldBytes(params, 'iv', size).length != size) {
            throw _invalid;
          }
          if (params.containsKey('aad') || params.containsKey('aadEncoding')) {
            if (!gcm) throw _invalid;
            cryptoFieldBytes(params, 'aad');
          }
        case 'xorBytes':
          fields(const {'key', 'keyEncoding', 'maxBytes'});
          if (cryptoFieldBytes(params, 'key', 4096).isEmpty) throw _invalid;
          if (params.containsKey('maxBytes')) positive('maxBytes');
        case 'reverseVerticalStrips':
          fields(const {'count', 'remainderMode', 'skipGif'});
          positive('count', min: 2, max: 256);
          if ((params['remainderMode'] ?? 'firstDest') != 'firstDest') {
            throw _invalid;
          }
        case 'reverseHorizontalStrips':
          fields(const {'count', 'maxHeight', 'skipGif'});
          positive('count', min: 2, max: 256);
          if (params.containsKey('maxHeight')) positive('maxHeight');
        case 'tileGrid':
          fields(const {'cols', 'rows', 'mapping', 'skipGif'});
          final n = positive('cols', max: 64) * positive('rows', max: 64);
          final values = params.remove('mapping');
          if (n < 2 ||
              n > 256 ||
              values is! List ||
              values.length != n ||
              values.any((v) => v is! int || v < 0 || v >= n) ||
              values.toSet().length != n) {
            throw _invalid;
          }
          mapping = List<int>.unmodifiable(values);
        case 'shuffledStrips':
          fields(const {'stripHeight', 'prng', 'seed', 'skipGif'});
          positive('stripHeight');
          if (params['prng'] != 'mulberry32') throw _invalid;
          final seed = params['seed'];
          if (seed is String && seed.isNotEmpty && seed.length <= 4096) {
            if (RegExp(r'^(?:0x[0-9a-f]{1,8}|[0-9a-f]{8})$',
                    caseSensitive: false)
                .hasMatch(seed)) {
              params['seed'] =
                  int.parse(seed.replaceFirst(RegExp('^0[xX]'), ''), radix: 16);
            } else {
              params['seed'] = int.parse(
                  sha256.convert(utf8.encode(seed)).toString().substring(0, 8),
                  radix: 16);
            }
          }
          positive('seed', min: 0, max: 0xffffffff);
        case 'stripMap':
          fields(const {
            'axis',
            'strips',
            'skipGif',
            'outputWidth',
            'outputHeight'
          });
          if (params.containsKey('outputWidth')) {
            positive('outputWidth', max: 8192);
          }
          if (params.containsKey('outputHeight')) {
            positive('outputHeight', max: 32768);
          }
          final values = params.remove('strips');
          if (!const ['vertical', 'horizontal'].contains(params['axis']) ||
              values is! List ||
              values.isEmpty ||
              values.length > 256) {
            throw _invalid;
          }
          for (final row in values) {
            if (row case [int src, int dst, int size]
                when src >= 0 && dst >= 0 && size > 0) {
              strips.add((src, dst, size));
            } else {
              throw _invalid;
            }
          }
        default:
          throw _invalid;
      }
      if (params.containsKey('skipGif') && params['skipGif'] is! bool) {
        throw _invalid;
      }
    } on FormatException {
      throw _invalid;
    }
    return PluginImageTransform._(
        Map.unmodifiable(params), mapping, List.unmodifiable(strips));
  }

  @override
  bool operator ==(Object other) =>
      other is PluginImageTransform &&
      mapEquals(_params, other._params) &&
      listEquals(_mapping, other._mapping) &&
      listEquals(_strips, other._strips);

  @override
  int get hashCode => Object.hash(
      Object.hashAllUnordered(
          _params.entries.map((e) => Object.hash(e.key, e.value))),
      Object.hashAll(_mapping),
      Object.hashAll(_strips));
}

Future<Uint8List> transformPluginImageBytes(
    Uint8List raw, PluginImageTransform? transform) async {
  if (raw.isEmpty || raw.length > maxPluginImageBytes) throw _failed;
  if (transform == null || transform.isPixelTransform) return raw;
  return Isolate.run(() {
    final params = transform._params;
    try {
      if (transform.type == 'xorBytes') {
        return xorRawBytes(raw, cryptoFieldBytes(params, 'key', 4096),
            maxBytes: params['maxBytes']);
      }
      final int prefix = params['prependedIvLength'] ?? 0;
      final int limit = params['maxBytes'] ?? raw.length;
      final end = min(raw.length, prefix + limit);
      var result = decryptRawAes(Uint8List.sublistView(raw, 0, end), params);
      if (end < raw.length) {
        result = Uint8List(result.length + raw.length - end)
          ..setAll(0, result)
          ..setRange(result.length, result.length + raw.length - end, raw, end);
      }
      if (params['outputFormat'] == 'dataUri') {
        final uri = ascii.decode(result);
        final prefix =
            RegExp(r'^data:image/(jpeg|jpg|png|webp|gif|avif|bmp);base64,')
                .firstMatch(uri);
        if (prefix == null ||
            uri.contains(RegExp(r'[^A-Za-z0-9+/=]'), prefix.end)) {
          throw _failed;
        }
        result = base64.decode(uri.substring(prefix.end));
      }
      if (result.isEmpty || result.length > maxPluginImageBytes) throw _failed;
      return result;
    } on FormatException {
      throw _failed;
    }
  });
}

ui.TargetImageSize checkedPluginImageSize(int width, int height) {
  if (width < 1 ||
      width > 8192 ||
      height < 1 ||
      height > 32768 ||
      width * height > 16 * 1024 * 1024) {
    throw _failed;
  }
  return const ui.TargetImageSize();
}

/// The recipient owns the codec, including when it is used for animation.
Future<ui.Codec> pluginImageCodec(Uint8List raw,
    {PluginImageTransform? transform}) async {
  final bytes = await transformPluginImageBytes(raw, transform);
  final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
  try {
    final descriptor = await ui.ImageDescriptor.encoded(buffer);
    try {
      checkedPluginImageSize(descriptor.width, descriptor.height);
      return _PluginCodec(descriptor, await descriptor.instantiateCodec());
    } catch (_) {
      descriptor.dispose();
      rethrow;
    }
  } on Exception {
    throw _failed;
  } finally {
    buffer.dispose();
  }
}

// Flutter reads the encoded descriptor lazily during getNextFrame.
class _PluginCodec implements ui.Codec {
  _PluginCodec(this._descriptor, this._codec);
  final ui.ImageDescriptor _descriptor;
  final ui.Codec _codec;

  @override
  int get frameCount => _codec.frameCount;

  @override
  int get repetitionCount => _codec.repetitionCount;

  @override
  Future<ui.FrameInfo> getNextFrame() async {
    try {
      return await _codec.getNextFrame();
    } on Exception {
      throw _failed;
    }
  }

  @override
  void dispose() {
    try {
      _codec.dispose();
    } finally {
      _descriptor.dispose();
    }
  }
}

Future<ui.Image> decodeAndTransformPluginImage(Uint8List raw,
    {PluginImageTransform? transform}) async {
  final codec = await pluginImageCodec(raw, transform: transform);
  try {
    final image = (await codec.getNextFrame()).image;
    if (transform == null ||
        !transform.isPixelTransform ||
        transform.skipsGif(raw)) {
      return image;
    }
    try {
      return await _reorder(image, transform);
    } finally {
      image.dispose();
    }
  } on Exception {
    throw _failed;
  } finally {
    codec.dispose();
  }
}

Future<ui.Image> _reorder(
    ui.Image image, PluginImageTransform transform) async {
  final params = transform._params;
  final w = image.width, h = image.height;
  final count = params['count'] as int?;
  final maxHeight = params['maxHeight'] as int?;
  final vertical = params['axis'] == 'vertical';
  final int width = params['outputWidth'] ?? w,
      height = params['outputHeight'] ?? h;
  checkedPluginImageSize(width, height);
  final dest = vertical ? height : width;
  final dim = vertical ? h : w;
  for (final (src, dst, size) in transform._strips) {
    // Subtraction also rejects positions that would overflow on addition.
    if (src > dim - size || dst > dest - size) throw _failed;
  }
  if (count != null &&
      ((transform.type == 'reverseVerticalStrips' ? h : w) < count ||
          (maxHeight != null && h >= maxHeight))) {
    return image.clone();
  }

  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  final paint = ui.Paint()
    ..filterQuality = ui.FilterQuality.none
    ..isAntiAlias = false;
  void copy(int sx, int sy, int dx, int dy, int width, int height) {
    final src = ui.Rect.fromLTWH(
        sx.toDouble(), sy.toDouble(), width.toDouble(), height.toDouble());
    canvas.drawImageRect(
        image,
        src,
        src.shift(ui.Offset((dx - sx).toDouble(), (dy - sy).toDouble())),
        paint);
  }

  try {
    switch (transform.type) {
      case 'reverseVerticalStrips':
        final base = h ~/ count!, rem = h % count;
        for (var i = 0; i < count; i++) {
          copy(0, base * (count - 1 - i), 0, i == 0 ? 0 : base * i + rem, w,
              i == 0 ? base + rem : base);
        }
      case 'reverseHorizontalStrips':
        final base = w ~/ count!;
        for (var i = 1; i < count; i++) {
          copy(w - base * i, 0, base * (i - 1), 0, base, h);
        }
        final last = w - base * (count - 1);
        copy(0, 0, w - last, 0, last, h);
      case 'tileGrid':
        final int cols = params['cols'], rows = params['rows'];
        (int, int, int, int) tile(int i) {
          final col = i % cols, row = i ~/ cols;
          final x = col * w ~/ cols, y = row * h ~/ rows;
          return (x, y, (col + 1) * w ~/ cols - x, (row + 1) * h ~/ rows - y);
        }
        for (final (dst, src) in transform._mapping.indexed) {
          final (sx, sy, sw, sh) = tile(src);
          final (dx, dy, dw, dh) = tile(dst);
          copy(sx, sy, dx, dy, min(sw, dw), min(sh, dh));
        }
      case 'shuffledStrips':
        final int step = params['stripHeight'];
        final order = List.generate(h ~/ step, (i) => i);
        int state = params['seed'];
        for (var i = order.length - 1; i > 0; i--) {
          state = (state + 0x6d2b79f5).toUnsigned(32);
          var t = ((state ^ (state >> 15)) * (state | 1)).toUnsigned(32);
          t = (t ^ (t + ((t ^ (t >> 7)) * (t | 61)))).toUnsigned(32);
          final j = ((t ^ (t >> 14)) * (i + 1)) >> 32;
          final tmp = order[i];
          order[i] = order[j];
          order[j] = tmp;
        }
        for (final (src, dst) in order.indexed) {
          copy(0, src * step, 0, dst * step, w, step);
        }
        final tail = order.length * step;
        if (tail < h) copy(0, tail, 0, tail, w, h - tail);
      case 'stripMap':
        for (final (src, dst, size) in transform._strips) {
          if (vertical) {
            copy(0, src, 0, dst, w, size);
          } else {
            copy(src, 0, dst, 0, size, h);
          }
        }
    }
    final picture = recorder.endRecording();
    try {
      return await picture.toImage(width, height);
    } finally {
      picture.dispose();
    }
  } finally {
    if (recorder.isRecording) recorder.endRecording().dispose();
  }
}
