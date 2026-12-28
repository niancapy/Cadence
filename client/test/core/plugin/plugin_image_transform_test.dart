import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:cadence_client/core/comic/comic_image_preloader.dart';
import 'package:cadence_client/core/comic/comic_models.dart';
import 'package:cadence_client/core/plugin/js_plugin_runtime.dart';
import 'package:cadence_client/core/plugin/plugin_crypto.dart';
import 'package:cadence_client/core/plugin/plugin_http.dart';
import 'package:cadence_client/core/plugin/plugin_image_transform.dart';
import 'package:cadence_client/core/plugin/plugin_models.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

import 'image_fixture.dart';
import 'test_runtime.dart';

const _key = '0123456789abcdef';
const _iv = 'fedcba9876543210';
const _cbc = {'type': 'aesDecrypt', 'cipher': 'CBC', 'key': _key, 'iv': _iv};
const _vertical = {'type': 'reverseVerticalStrips', 'count': 10};
const _horizontal = {
  'type': 'reverseHorizontalStrips',
  'count': 3,
  'maxHeight': 4000
};
const _grid = {
  'type': 'tileGrid',
  'cols': 4,
  'rows': 4,
  'mapping': [1, 2, 0, 3, 5, 6, 4, 7, 9, 10, 8, 11, 13, 14, 12, 15]
};
const _strip = {
  'type': 'stripMap',
  'axis': 'vertical',
  'strips': [
    [0, 3, 2],
    [2, 0, 3]
  ]
};

Uint8List _encrypt(List<int> data, Map<String, dynamic> params) =>
    base64Decode(pluginCrypto('crypto.aesEncrypt', {
      ...params,
      'plaintext': base64Encode(data),
      'inputEncoding': 'base64'
    }));

Future<void> _expectPage(
    Uint8List bytes, Map<String, dynamic> params, Uint8List pixels) async {
  final first = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  final second = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  final seen = <String?>[];
  first.listen((request) async {
    seen.add(request.headers.value('X-Private'));
    await request.response
        .redirect(Uri.parse('http://127.0.0.1:${second.port}/asset'));
  });
  second.listen((request) async {
    seen.add(request.headers.value('X-Private'));
    request.response.add(bytes);
    await request.response.close();
  });
  final loader = ComicImagePreloader();
  try {
    final page = ComicPageSource(
        index: 0,
        url: 'http://127.0.0.1:${first.port}/page',
        httpHeaders: const {'X-Private': 'local'},
        imageTransform: PluginImageTransform.fromJson(params));
    final done = Completer<void>();
    loader.addListener(done.complete);
    loader.show([page], [0]);
    await done.future.timeout(const Duration(seconds: 10));
    expect(seen, ['local', null]);
    expect(loader.error(page), isNull, reason: params['type']);
    final image = loader.image(page)!;
    expect(await imageRgba(image), orderedEquals(pixels));
    loader.invalidate();
    expect(image.debugDisposed, isTrue);
  } finally {
    loader.dispose();
    await first.close(force: true);
    await second.close(force: true);
  }
}

void main() {
  test('strip permutation, tail and cropped canvas', () async {
    const shuffle = {
      'type': 'shuffledStrips',
      'stripHeight': 2,
      'prng': 'mulberry32',
      'seed': 1
    };
    for (final h in [10, 11]) {
      final input = await imageFixture(2, h,
          ys: [8, 9, 4, 5, 2, 3, 0, 1, 6, 7, if (h == 11) 10]);
      await _expectPage(input.png, shuffle, (await imageFixture(2, h)).pixels);
    }
    final keyed = await imageFixture(2, 10, ys: [4, 5, 0, 1, 2, 3, 6, 7, 8, 9]);
    for (final seed in ['salt|2|page', '91e22cfe']) {
      await _expectPage(keyed.png, {...shuffle, 'seed': seed},
          (await imageFixture(2, 10)).pixels);
    }
    final crop = {
      'type': 'stripMap',
      'axis': 'vertical',
      'strips': [
        [0, 0, 2]
      ],
      'outputHeight': 2,
      'outputWidth': 1
    };
    await _expectPage((await imageFixture(2, 4)).png, crop,
        (await imageFixture(1, 2)).pixels);
    for (final bad in [
      {...crop, 'outputHeight': 32769},
      {...crop, 'outputWidth': 0},
      {...shuffle, 'seed': ''},
      {...shuffle, 'seed': 0x100000000},
      {...shuffle, 'prng': 'invalid'},
      {...shuffle, 'stripHeight': 0},
      {..._cbc, 'maxBytes': 0},
      {..._cbc, 'maxBytes': 16777217}
    ]) {
      expect(() => PluginImageTransform.fromJson(bad), throwsFormatException);
    }
  });
  test('AES prefix leaves plaintext tail intact', () async {
    final png = (await imageFixture(2, 3)).png;
    final params = {..._cbc, 'padding': 'none'};
    final bytes = Uint8List.fromList(
        [..._encrypt(png.sublist(0, 16), params), ...png.skip(16)]);
    expect(
        await transformPluginImageBytes(
            bytes, PluginImageTransform.fromJson({...params, 'maxBytes': 16})),
        png);
    await expectLater(
        transformPluginImageBytes(
            bytes, PluginImageTransform.fromJson({...params, 'maxBytes': 15})),
        throwsFormatException);
  });
  test(
      'QuickJS parses local list, detail and page transforms without serializing them',
      () async {
    await buildQuickJs(directory: 'transform_quickjs');
    final runtime = JsPluginRuntime(storage: MemoryStorage());
    addTearDown(runtime.dispose);
    await runtime.loadPluginScript('''
      globalThis.manifest={schemaVersion:2,id:"test.image",name:"Fixture",version:"1.0",
        mediaType:"comic",lang:"zh",nsfw:false,capabilities:["search","detail","pages"]};
      const item={mediaId:"book",title:"Book",cover:"https://cdn.test/cover",
        coverTransform:${jsonEncode(_cbc)}};
      globalThis.search=async()=>({items:[item],hasNextPage:false});
      globalThis.getDetail=async()=>({...item,chapters:[{chapter_id:"one",index:0,title:"Chapter"}]});
      globalThis.getChapterPages=async(book,id)=>({pages:[{index:0,url:"https://cdn.test/page",
        imageTransform:id==="bad"?{type:"unknown"}:${jsonEncode(_grid)}}]});
    ''');
    final item = (await runtime.search('book')).single;
    expect(item.coverTransform, PluginImageTransform.fromJson(_cbc));
    expect(item.toJson().containsKey('coverTransform'), isFalse);
    expect((await runtime.getComicDetail('book')).coverTransform,
        item.coverTransform);
    final pages = await runtime.getChapterPages('book', 'one');
    expect(pages.single.imageTransform, PluginImageTransform.fromJson(_grid));
    await expectLater(
        runtime.getChapterPages('book', 'bad'), throwsFormatException);
  });

  test('real AES images through both HTTP origins and the preload window',
      () async {
    final original = await imageFixture(6, 5);
    final png = original.png;
    final aligned = Uint8List((png.length + 15) ~/ 16 * 16)..setAll(0, png);
    const none = {..._cbc, 'padding': 'none'};
    await _expectPage(_encrypt(aligned, none), none, original.pixels);
    const longKey = '$_key$_key';
    final cipher = _encrypt(png, {..._cbc, 'key': longKey});
    await _expectPage(
        Uint8List.fromList([...utf8.encode(_iv), ...cipher]),
        {
          'type': 'aesDecrypt',
          'cipher': 'CBC',
          'key': longKey,
          'prependedIvLength': 16
        },
        original.pixels);
    final uri = 'data:image/png;base64,${base64Encode(png)}';
    await _expectPage(
        _encrypt(ascii.encode(uri), _cbc),
        {
          'type': 'aesDecrypt',
          'cipher': 'CBC',
          'outputFormat': 'dataUri',
          'keyEncoding': 'hex',
          'key': '30313233343536373839616263646566',
          'ivEncoding': 'base64',
          'iv': base64Encode(utf8.encode(_iv))
        },
        original.pixels);
    for (final cipher in ['ECB', 'CTR', 'GCM']) {
      final params = {
        'type': 'aesDecrypt',
        'cipher': cipher,
        'key': _key,
        if (cipher == 'CTR') 'iv': _iv,
        if (cipher == 'GCM') ...{
          'iv': '123456789012',
          'aad': 'YWJj',
          'aadEncoding': 'base64'
        }
      };
      await _expectPage(_encrypt(png, params), params, original.pixels);
    }
  });

  test('prefix and full XOR use a cyclic key without mutating the input',
      () async {
    final original = await imageFixture(3, 4);
    for (final length in [7, original.png.length]) {
      final bytes = Uint8List.fromList(original.png);
      for (var i = 0; i < length; i++) {
        bytes[i] ^= i.isEven ? 0x01 : 0x23;
      }
      final copy = bytes.sublist(0);
      await _expectPage(
          bytes,
          {
            'type': 'xorBytes',
            'key': '0123',
            'keyEncoding': 'hex',
            if (length == 7) 'maxBytes': 7
          },
          original.pixels);
      expect(bytes, orderedEquals(copy));
    }
  });

  test('103 rows restore a 13-row first destination strip', () async {
    final rows = [
      for (final start in [93, 83, 73, 63, 53, 43, 33, 23, 13])
        for (var j = 0; j < 10; j++) start + j,
      for (var j = 0; j < 13; j++) j
    ];
    final input = await imageFixture(3, 103, ys: rows);
    await _expectPage(
        input.png, _vertical, (await imageFixture(3, 103)).pixels);
  });

  test(
      'horizontal remainder at right, maxHeight inclusive and tiny images unchanged',
      () async {
    final input = await imageFixture(8, 3, xs: [4, 5, 6, 7, 2, 3, 0, 1]);
    await _expectPage(
        input.png, _horizontal, (await imageFixture(8, 3)).pixels);
    final tall = await imageFixture(3, 4000);
    await _expectPage(tall.png, _horizontal, tall.pixels);
    await _expectPage(input.png, _vertical, input.pixels);
  });

  test(
      'non-divisible 4x4 grid uses destination-to-source indices and clips to smaller tile',
      () async {
    final input = await imageFixture(9, 9, xs: [4, 5, 0, 1, 2, 3, 6, 7, 8]);
    await _expectPage(input.png, _grid, (await imageFixture(9, 9)).pixels);
    final mixed = await imageFixture(3, 1, xs: [1, 0, 2]);
    await _expectPage(
        mixed.png,
        {
          'type': 'tileGrid',
          'cols': 2,
          'rows': 1,
          'mapping': [1, 0]
        },
        Uint8List.fromList([0, 0, 123, 255, 1, 0, 123, 255, 0, 0, 0, 0]));
  });

  test('unequal stripMap restores both axes', () async {
    final expected = (await imageFixture(5, 5)).pixels;
    const order = [3, 4, 0, 1, 2];
    await _expectPage(
        (await imageFixture(5, 5, ys: order)).png, _strip, expected);
    await _expectPage((await imageFixture(5, 5, xs: order)).png,
        {..._strip, 'axis': 'horizontal'}, expected);
  });

  test('unknown, ambiguous, malformed and excessive parameters fail privately',
      () {
    final invalid = <Object?>[
      null,
      [],
      {},
      {'type': 'script', 'key': _key},
      {..._cbc, 'key': null},
      {..._cbc, 'keyEncoding': 'ascii'},
      {..._cbc, 'iv': 'short'},
      {..._cbc, 'key': 'short'},
      {..._cbc, 'cipher': 'ECB'},
      {..._cbc, 'cipher': 'CTR', 'padding': 'pkcs7'},
      {..._cbc, 'padding': 'zero'},
      {..._cbc, 'outputFormat': 'html'},
      {..._cbc, 'aad': 'secret'},
      {..._cbc, 'prependedIvLength': 16},
      {..._cbc, 'extra': 0},
      {'type': 'aesDecrypt', 'cipher': 'CBC', 'key': _key},
      {
        'type': 'aesDecrypt',
        'cipher': 'GCM',
        'key': _key,
        'prependedIvLength': 16
      },
      {'type': 'xorBytes', 'key': ''},
      {'type': 'xorBytes', 'key': 'x' * 4097},
      {'type': 'xorBytes', 'key': 'abc', 'maxBytes': 0},
      {..._vertical, 'count': 1},
      {..._vertical, 'count': 257},
      {..._vertical, 'count': 2.0},
      {..._vertical, 'remainderMode': 'last'},
      {..._vertical, 'skipGif': 'yes'},
      {..._horizontal, 'maxHeight': 0},
      {..._grid, 'rows': 65},
      {..._grid, 'rows': 64, 'cols': 64},
      {
        ..._grid,
        'mapping': [1, 0]
      },
      {..._grid, 'mapping': List.filled(16, 0)},
      {
        ..._grid,
        'mapping': [...List.generate(15, (i) => i), 16]
      },
      {..._strip, 'axis': 'x'},
      {..._strip, 'strips': []},
      for (final row in [
        [0, 1],
        [0, 1, 0],
        [-1, 0, 1],
        [1, 0, 2.0]
      ])
        {
          ..._strip,
          'strips': [row]
        },
      {
        ..._strip,
        'strips': List.filled(257, [0, 0, 1])
      }
    ];
    for (final params in invalid) {
      expect(
          () => PluginImageTransform.fromJson(params),
          throwsA(isA<FormatException>().having((e) => e.toString(),
              'sanitized', 'FormatException: Invalid image transform')));
    }
    expect(
        () => MediaSearchItem.fromJson(
            {'mediaId': 'one', 'coverTransform': _cbc}),
        throwsFormatException);
  });

  test(
      'wrong keys, damaged padding, authentication and unsafe data URIs are rejected',
      () async {
    final png = (await imageFixture(4, 3)).png;
    final padded = _encrypt(png, _cbc);
    final broken = padded.sublist(0);
    broken[broken.length - 17] ^= 0xff;
    const gcm = {
      'type': 'aesDecrypt',
      'cipher': 'GCM',
      'iv': '123456789012',
      'key': _key
    };
    final invalidTag = _encrypt(png, gcm);
    invalidTag.last ^= 1;
    for (final (bytes, params) in <(Uint8List, Map<String, dynamic>)>[
      (padded, {..._cbc, 'key': _iv}),
      (broken, _cbc),
      (invalidTag, gcm),
      (Uint8List(17), _cbc),
      for (final uri in [
        'data:image/svg+xml;base64,',
        'data:text/html;base64,',
        'data:image/png;base64,%'
      ])
        (
          _encrypt(ascii.encode('$uri${base64Encode(png)}'), _cbc),
          {..._cbc, 'outputFormat': 'dataUri'}
        )
    ]) {
      await expectLater(
          decodeAndTransformPluginImage(bytes,
              transform: PluginImageTransform.fromJson(params)),
          throwsA(isA<FormatException>().having((e) => e.toString(),
              'sanitized', 'FormatException: Image transform failed')));
    }
  });

  test('16 MiB applies to streaming responses, raw input and cancellation',
      () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    var requests = 0;
    server.listen((request) async {
      requests++;
      final chunk = Uint8List(1024 * 1024);
      for (var i = 0; i < 16; i++) {
        request.response.add(chunk);
      }
      if (request.uri.path == '/over') request.response.add([1]);
      await request.response.close();
    });
    final url = 'http://127.0.0.1:${server.port}';
    final canceled = CancelToken()..cancel();
    await expectLater(pluginImageBytes(url, {}, cancelToken: canceled),
        throwsFormatException);
    expect((await pluginImageBytes(url, {})).length, 16 * 1024 * 1024);
    await expectLater(pluginImageBytes('$url/over', {}), throwsFormatException);
    expect(requests, 2);
    await expectLater(
        transformPluginImageBytes(Uint8List(16 * 1024 * 1024 + 1), null),
        throwsFormatException);
  });

  test(
      'GIF signature skips pixel maps unless disabled, dimensions are checked first',
      () async {
    final gif =
        base64Decode('R0lGODlhAQABAIAAAAAAAP///ywAAAAAAQABAAACAUwAOw==');
    final image = await decodeAndTransformPluginImage(gif,
        transform: PluginImageTransform.fromJson(_strip));
    try {
      expect(await imageRgba(image), [255, 255, 255, 255]);
    } finally {
      image.dispose();
    }
    await expectLater(
        decodeAndTransformPluginImage(gif,
            transform:
                PluginImageTransform.fromJson({..._strip, 'skipGif': false})),
        throwsFormatException);
    for (final (w, h) in [(8193, 1), (1, 32769), (4096, 4097)]) {
      final header = ByteData.sublistView(gif);
      header.setUint16(6, w, Endian.little);
      header.setUint16(8, h, Endian.little);
      await expectLater(
          decodeAndTransformPluginImage(gif,
              transform: PluginImageTransform.fromJson(_strip)),
          throwsFormatException);
    }
  });

  test('out-of-range strips and late results release native resources',
      () async {
    final png = (await imageFixture(4, 5)).png;
    final images = <ui.Image>[], pictures = <ui.Picture>[];
    final oldImage = ui.Image.onCreate, oldPicture = ui.Picture.onCreate;
    ui.Image.onCreate = images.add;
    ui.Picture.onCreate = pictures.add;
    addTearDown(() {
      ui.Image.onCreate = oldImage;
      ui.Picture.onCreate = oldPicture;
    });
    for (final row in [
      [0, 4, 2],
      [4, 0, 2],
      [0x7fffffffffffffff, 0, 1]
    ]) {
      await expectLater(
          decodeAndTransformPluginImage(png,
              transform: PluginImageTransform.fromJson({
                ..._strip,
                'strips': [row]
              })),
          throwsFormatException);
    }
    final future = Completer<ui.Image>();
    final loader = ComicImagePreloader(load: (_) => future.future);
    loader.show([ComicPageSource(index: 0, url: 'https://example.test')], [0]);
    loader.dispose();
    final output = await decodeAndTransformPluginImage(png,
        transform: PluginImageTransform.fromJson(_strip));
    future.complete(output);
    await Future<void>.delayed(Duration.zero);
    expect(output.debugDisposed, isTrue);
    expect(images.length, greaterThanOrEqualTo(5));
    expect(images.every((image) => image.debugDisposed), isTrue);
    expect(pictures.single.debugDisposed, isTrue);
  });
}
