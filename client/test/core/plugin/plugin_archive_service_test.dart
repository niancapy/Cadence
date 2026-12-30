import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:cadence_client/core/plugin/plugin_archive_service.dart';
import 'package:cadence_client/core/plugin/plugin_zip_core.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';

const _mib = 1024 * 1024;
const _plain = [97, 98, 99]; // "abc", CRC-32 352441c2
final _uri = Uri.parse('https://example.org/chapter.cbz');

Uint8List _zip(
  List<String> names, {
  int method = 0,
  int flags = 0,
  int attrs = 0,
  int crc = 0x352441c2,
  int size = 3,
  int localExtra = 0,
  int comment = 0,
  int endComment = 0,
  bool zip64 = false,
  List<int>? payload,
}) {
  final body = BytesBuilder();
  final cd = BytesBuilder();
  for (final name in names) {
    final raw = utf8.encode(name);
    final compression = name.endsWith('.png') ? 8 : method;
    final data = payload ??
        (compression == 8 ? ZLibEncoder(raw: true).convert(_plain) : _plain);
    final descriptor = flags & 8 != 0;
    final offset = body.length;
    final header = ByteData(30)
      ..setUint32(0, 0x04034b50, Endian.little)
      ..setUint16(4, zip64 ? 45 : 20, Endian.little)
      ..setUint16(6, flags, Endian.little)
      ..setUint16(8, compression, Endian.little)
      ..setUint32(14, descriptor ? 0 : crc, Endian.little)
      ..setUint32(
          18,
          descriptor
              ? 0
              : zip64
                  ? 0xffffffff
                  : data.length,
          Endian.little)
      ..setUint32(
          22,
          descriptor
              ? 0
              : zip64
                  ? 0xffffffff
                  : size,
          Endian.little)
      ..setUint16(26, raw.length, Endian.little)
      ..setUint16(28, zip64 ? 20 : localExtra, Endian.little);
    final extra = ByteData(28)
      ..setUint16(0, 1, Endian.little)
      ..setUint16(2, 16, Endian.little)
      ..setUint64(4, size, Endian.little)
      ..setUint64(12, data.length, Endian.little)
      ..setUint64(20, offset, Endian.little);
    body
      ..add(header.buffer.asUint8List())
      ..add(raw)
      ..add(zip64 ? extra.buffer.asUint8List(0, 20) : Uint8List(localExtra))
      ..add(data);
    if (descriptor) {
      final dd = ByteData(16)
        ..setUint32(0, 0x08074b50, Endian.little)
        ..setUint32(4, crc, Endian.little)
        ..setUint32(8, data.length, Endian.little)
        ..setUint32(12, size, Endian.little);
      body.add(dd.buffer.asUint8List());
    }
    final central = ByteData(46)
      ..setUint32(0, 0x02014b50, Endian.little)
      ..setUint16(6, zip64 ? 45 : 20, Endian.little)
      ..setUint16(8, flags, Endian.little)
      ..setUint16(10, compression, Endian.little)
      ..setUint32(16, crc, Endian.little)
      ..setUint32(20, zip64 ? 0xffffffff : data.length, Endian.little)
      ..setUint32(24, zip64 ? 0xffffffff : size, Endian.little)
      ..setUint16(28, raw.length, Endian.little)
      ..setUint16(30, zip64 ? 28 : 0, Endian.little)
      ..setUint16(32, comment, Endian.little)
      ..setUint32(38, attrs, Endian.little)
      ..setUint32(42, zip64 ? 0xffffffff : offset, Endian.little);
    cd
      ..add(central.buffer.asUint8List())
      ..add(raw);
    if (zip64) {
      extra.setUint16(2, 24, Endian.little);
      cd.add(extra.buffer.asUint8List());
    }
    cd.add(Uint8List(comment));
  }
  final start = body.length;
  final length = cd.length;
  body.add(cd.takeBytes());
  if (zip64) {
    final records = ByteData(76)
      ..setUint32(0, 0x06064b50, Endian.little)
      ..setUint64(4, 44, Endian.little)
      ..setUint64(24, names.length, Endian.little)
      ..setUint64(32, names.length, Endian.little)
      ..setUint64(40, length, Endian.little)
      ..setUint64(48, start, Endian.little)
      ..setUint32(56, 0x07064b50, Endian.little)
      ..setUint64(64, body.length, Endian.little)
      ..setUint32(72, 1, Endian.little);
    body.add(records.buffer.asUint8List());
  }
  final end = ByteData(22)
    ..setUint32(0, 0x06054b50, Endian.little)
    ..setUint16(8, zip64 ? 0xffff : names.length, Endian.little)
    ..setUint16(10, zip64 ? 0xffff : names.length, Endian.little)
    ..setUint32(12, zip64 ? 0xffffffff : length, Endian.little)
    ..setUint32(16, zip64 ? 0xffffffff : start, Endian.little)
    ..setUint16(20, endComment, Endian.little);
  body
    ..add(end.buffer.asUint8List())
    ..add(Uint8List(endComment));
  return body.takeBytes();
}

void main() {
  late Directory root;
  late PluginArchiveService service;
  late Uint8List archive;
  final requests = <String>[];
  var unsupported = false;
  var complete = false;
  var wrongRange = false;
  var downloads = 0;
  Future<int> Function(Future<void> Function(List<int>))? customStream;

  Future<List<PluginZipEntry>> list([String repo = 'repo', String id = 'id']) =>
      service.listRemoteEntries(
          repoUrl: repo,
          pluginId: id,
          uri: _uri,
          headers: const {'Referer': 'reader'});
  Future<Uint8List> read(PluginZipEntry entry) => service.extractPageBytes(
      repoUrl: 'repo',
      pluginId: 'id',
      uri: _uri,
      headers: const {'Referer': 'reader'},
      entry: PluginZipEntry.fromJson(entry.toJson()));
  setUp(() async {
    root = await Directory.systemTemp.createTemp('archive-test-');
    requests.clear();
    unsupported = complete = wrongRange = false;
    downloads = 0;
    customStream = null;
    archive = _zip(['a.jpg']);
    service = PluginArchiveService(
        cacheRoot: root,
        rangeFetcher: (
            {required uri,
            required rangeHeader,
            required headers,
            required maxBytes,
            required timeout}) async {
          expect(uri, _uri);
          expect(headers, {'Referer': 'reader'});
          expect(timeout, const Duration(seconds: 15));
          requests.add(rangeHeader);
          if (unsupported) {
            return ArchiveRangeResult(
                statusCode: 200,
                truncated: !complete,
                bytes: complete ? archive : Uint8List(0));
          }
          final parts = rangeHeader.substring(6).split('-');
          final suffix = parts.first.isEmpty;
          final start = suffix
              ? max(0, archive.length - int.parse(parts.last))
              : int.parse(parts.first);
          final end = suffix
              ? archive.length
              : min(archive.length, int.parse(parts.last) + 1);
          expect(maxBytes, suffix ? 65558 : int.parse(parts.last) + 1 - start);
          return ArchiveRangeResult(
              statusCode: 206,
              contentRange:
                  'bytes ${wrongRange ? 1 : start}-${end - 1}/${archive.length}',
              bytes: archive.sublist(start, end));
        },
        streamFetcher: (
            {required uri,
            required headers,
            required maxBytes,
            required timeout,
            required onChunk}) async {
          downloads++;
          expect(maxBytes, 128 * _mib);
          expect(headers, {'Referer': 'reader'});
          if (customStream != null) return customStream!(onChunk);
          await onChunk(archive.sublist(0, 12));
          await onChunk(archive.sublist(12));
          return archive.length;
        });
  });
  tearDown(() async {
    await service.dispose();
    expect(await root.exists(), isFalse);
  });

  test('one tail, stable case-insensitive images, exact seven-field roundtrip',
      () async {
    archive = _zip([
      'z.png',
      'b.JPG',
      'B.jpg',
      'dir/',
      '__MACOSX/x.jpg',
      'x.txt',
      'a.Avif',
      'c.BMP',
      'd.webp',
      'e.gif',
      'f.jpeg'
    ]);
    final entries = await list();
    expect(entries.map((e) => e.name), [
      'a.Avif',
      'b.JPG',
      'B.jpg',
      'c.BMP',
      'd.webp',
      'e.gif',
      'f.jpeg',
      'z.png'
    ]);
    expect(requests, ['bytes=-65558']);
    expect(entries[1].toJson(), {
      'name': 'b.JPG',
      'offset': 40,
      'compressedSize': 3,
      'uncompressedSize': 3,
      'method': 0,
      'crc32': 0x352441c2,
      'lfhAllowance': 547
    });
    expect(await read(entries[1]), _plain);
    expect(await read(entries.last), _plain);
    expect(requests, ['bytes=-65558', 'bytes=40-589', 'bytes=0-551']);
  });

  test('100 pages fetch only the directory and page 42', () async {
    archive = _zip(List.generate(100, (i) => '${100 + i}.jpg'), comment: 700);
    final pages = await list();
    expect(pages.length, 100);
    expect(await read(pages[42]), _plain);
    expect(requests, ['bytes=-65558', 'bytes=4000-79299', 'bytes=1680-2231']);
  });

  test('one exact extension for a larger LFH', () async {
    archive = _zip(['a.jpg'], localExtra: 600);
    expect(await read((await list()).single), _plain);
    expect(requests, ['bytes=-65558', 'bytes=0-549', 'bytes=550-637']);
  });

  for (final comment in [0, 65535]) {
    test('ZIP64 locator, sizes, offset, LFH with comment $comment', () async {
      archive = _zip(['a.jpg', 'b.png'], zip64: true, endComment: comment);
      final pages = await list();
      expect(pages.last.offset, 58);
      expect(pages.last.lfhAllowance, 575);
      expect(await read(pages.last), _plain);
      if (comment == 0) expect(requests, ['bytes=-65558', 'bytes=58-637']);
    });
  }
  test('ZIP64 remote offsets above 4 GiB retain their high bits', () async {
    const base = 0x100000000;
    final body = _zip(['a.jpg'], zip64: true);
    expect(body.length, 235);
    ByteData.sublistView(body)
      ..setUint64(129, base, Endian.little)
      ..setUint64(185, base + 58, Endian.little)
      ..setUint64(201, base + 137, Endian.little);
    final large = PluginArchiveService(
      streamFetcher: service.streamFetcher,
      rangeFetcher: (
          {required uri,
          required rangeHeader,
          required headers,
          required maxBytes,
          required timeout}) async {
        requests.add(rangeHeader);
        final bytes = rangeHeader == 'bytes=-65558'
            ? (Uint8List(65558)..setAll(65558 - 235, body))
            : body;
        return ArchiveRangeResult(
            statusCode: 206,
            bytes: bytes,
            contentRange:
                'bytes ${base + 235 - bytes.length}-4294967530/4294967531');
      },
    );
    addTearDown(large.dispose);
    final pages = await large.listRemoteEntries(
        repoUrl: 'repo', pluginId: 'id', uri: _uri);
    expect(pages.single.offset, base);
    expect(
        await large.extractPageBytes(
            repoUrl: 'repo', pluginId: 'id', uri: _uri, entry: pages.single),
        _plain);
    expect(requests, ['bytes=-65558', 'bytes=4294967296-4294967873']);
  });
  test('reject corrupt ZIP64 locator, negative uint64 and missing extra',
      () async {
    for (final index in [
      38 + 20 + 51,
      58 + 51 + 4 + 7,
      58 + 79 + 56,
      58 + 79 + 72
    ]) {
      archive = _zip(['a.jpg'], zip64: true);
      archive[index] ^= 0x80;
      await expectLater(list(), throwsFormatException);
    }
  });
  test('reject incorrect Content-Range before parsing', () async {
    wrongRange = true;
    await expectLater(list(), throwsFormatException);
  });

  for (final small in [true, false]) {
    test(
        '200 ${small ? "complete" : "streamed"} caches by source, seeks locally and clears',
        () async {
      unsupported = true;
      complete = small;
      archive = _zip(['a.jpg', 'b.png'], localExtra: 600);
      final entries = await list();
      final partition = sha256.convert(utf8.encode('["repo","id"]'));
      final digest = sha256.convert(utf8.encode(_uri.toString()));
      final file = File('${root.path}/$partition/$digest.zip');
      expect(await file.length(), archive.length);
      expect(await read(entries.last), _plain);
      expect(requests, ['bytes=-65558']);
      expect(downloads, small ? 0 : 1);
      await list('second');
      await list('repo', 'other');
      expect(await root.list().length, 3);
      await service.clearSourcePartition('repo', 'id');
      await service.clearSourcePartition('repo', 'id');
      expect(await file.parent.exists(), isFalse);
      expect(await root.list().length, 2);
      await service.clearAll();
      expect(await root.exists(), isFalse);
      expect((await list()).length, 2);
      expect(await file.exists(), isTrue);
    });
  }

  test('LRU evicts only oldest before crossing 256 MiB across partitions',
      () async {
    unsupported = complete = true;
    final old = File('${root.path}/old/old.zip');
    final recent = File('${root.path}/recent/recent.zip');
    for (final file in [old, recent]) {
      await file.create(recursive: true);
      final out = await file.open(mode: FileMode.write);
      await out.truncate(128 * _mib);
      await out.close();
    }
    await old.setLastModified(DateTime.utc(2000));
    await list();
    expect(await old.exists(), isFalse);
    expect(await recent.length(), 128 * _mib);
  });

  test('streaming overflow aborts immediately and removes partial file',
      () async {
    unsupported = true;
    customStream = (add) async {
      await add([1]);
      await add(Uint8List(128 * _mib));
      fail('accepted a byte past the cap');
    };
    await expectLater(list(), throwsFormatException);
    expect(await root.list(recursive: true).where((f) => f is File).length, 0);
  });

  test('clearing a partition fences a late stream write', () async {
    unsupported = true;
    final started = Completer<void>();
    final resume = Completer<void>();
    customStream = (add) async {
      await add([1]);
      started.complete();
      await resume.future;
      await add(archive);
      return archive.length + 1;
    };
    final pending = expectLater(list(), throwsStateError);
    await started.future;
    await service.clearSourcePartition('repo', 'id');
    expect(await root.list().length, 0);
    resume.complete();
    await pending;
    expect(await root.list().length, 0);
  });

  test('failed download or invalid directory leaves no cached ZIP', () async {
    unsupported = true;
    customStream = (add) async {
      await add([1]);
      throw const HttpException('interrupted');
    };
    await expectLater(list(), throwsA(isA<HttpException>()));
    complete = true;
    archive = _zip(['../a.jpg']);
    await expectLater(list(), throwsFormatException);
    expect(await root.list(recursive: true).where((e) => e is File).length, 0);
  });

  test('unsafe, duplicate and disguised paths are rejected before filtering',
      () async {
    for (final names in [
      for (final name in [
        '',
        '../a.jpg',
        r'a\b.jpg',
        '/abs.jpg',
        'C:a.jpg',
        'x/./a.jpg',
        'a//b.jpg',
        'x/\x1f.png',
        'a\x7f.gif',
        '__MACOSX/../x.txt'
      ])
        [name],
      ['a.jpg', 'a.jpg'],
      ['dir/', 'dir'],
      ['x.txt', 'x.txt']
    ]) {
      archive = _zip(names);
      await expectLater(list(), throwsFormatException,
          reason: names.toString());
    }
  });
  test(
      'reject volume, symlink, encryption, unsupported method even on ignored files',
      () async {
    for (final bad in [
      _zip(['a.jpg'])..[93] = 1,
      _zip(['a.jpg'])..[72] = 1,
      _zip(['a.jpg'], attrs: 0xa0000000),
      _zip(['a.jpg'], flags: 1),
      _zip(['a.jpg'], flags: 64),
      _zip(['x.txt'], method: 12),
    ]) {
      archive = bad;
      await expectLater(list(), throwsFormatException);
    }
  });
  test('bounds on entries, directory, per-page sizes and total image output',
      () async {
    for (final bad in [
      _zip(List.generate(2049, (i) => '$i.jpg')),
      _zip(List.generate(64, (i) => '$i.jpg'), comment: 65535),
      _zip(['a.jpg'], size: 16 * _mib + 1, method: 8),
      _zip(['a.png'], payload: Uint8List(16 * _mib + 1)),
      _zip(List.generate(33, (i) => '$i.png'), size: 16 * _mib),
    ]) {
      archive = bad;
      await expectLater(list(), throwsFormatException);
    }
    expect(requests, List.filled(5, 'bytes=-65558'));
  });

  test('concurrent JSON page lookups retain their own source directory',
      () async {
    final gate = Completer<void>();
    var probes = 0;
    final concurrent = PluginArchiveService(
      streamFetcher: service.streamFetcher,
      rangeFetcher: (
          {required uri,
          required rangeHeader,
          required headers,
          required maxBytes,
          required timeout}) async {
        final bytes = _zip(['${uri.host}.jpg']);
        if (rangeHeader == 'bytes=-65558') {
          if (++probes == 2) gate.complete();
          await gate.future;
        }
        return ArchiveRangeResult(
            statusCode: 206,
            bytes: bytes,
            contentRange: 'bytes 0-${bytes.length - 1}/${bytes.length}');
      },
    );
    addTearDown(concurrent.dispose);
    final pages = await Future.wait([
      for (final host in ['a', 'b'])
        concurrent.extractPageBytes(
            repoUrl: 'repo',
            pluginId: 'id',
            uri: Uri.https(host),
            entry: PluginZipEntry.fromJson({
              'name': '$host.jpg',
              'offset': 0,
              'compressedSize': 3,
              'uncompressedSize': 3,
              'method': 0,
              'crc32': 0x352441c2,
              'lfhAllowance': 547
            })),
    ]);
    expect(pages, [_plain, _plain]);
    expect(probes, 2);
  });

  test('reject untrusted JSON and page metadata differing from verified CD',
      () async {
    final json = (await list()).single.toJson();
    for (final change in [
      {'unknown': 1},
      {'offset': -1},
      {'offset': 1.2},
      {'name': 'x.txt'},
      {'name': '../a.jpg'},
      {'method': 12},
      {'crc32': 0x100000000},
      {'lfhAllowance': 65537},
      {'compressedSize': 16 * _mib + 1},
    ]) {
      expect(() => PluginZipEntry.fromJson({...json, ...change}),
          throwsFormatException);
    }
    await expectLater(read(PluginZipEntry.fromJson({...json, 'crc32': 1})),
        throwsFormatException);
    expect(requests, ['bytes=-65558']);
  });
  test(
      'LFH signature, method, encryption, sizes, filename and bit 3 must match',
      () async {
    for (final index in [0, 6, 8, 14, 18, 22, 30]) {
      archive = _zip(['a.jpg']);
      archive[index] ^= 1;
      await expectLater(read((await list()).single), throwsFormatException,
          reason: 'LFH $index');
    }
    for (final index in [6, 46]) {
      archive = _zip(['a.jpg']);
      archive[index] = 8;
      await expectLater(read((await list()).single), throwsFormatException);
    }
  });

  test('descriptor survives JSON, requires zero LFH and matching CRC/sizes',
      () async {
    archive = _zip(['a.jpg'], flags: 8);
    expect(await read((await list()).single), _plain);
    for (final index in [6, 14, 18, 22, 42, 46, 50]) {
      archive = _zip(['a.jpg'], flags: 8);
      archive[index] ^= index == 6 ? 8 : 1;
      await expectLater(read((await list()).single), throwsFormatException);
    }
  });
  test('CRC and DEFLATE end boundary checked even for matching output length',
      () async {
    final deflate = ZLibEncoder(raw: true).convert(_plain);
    for (final bad in [
      _zip(['a.jpg'], crc: 1),
      _zip(['a.png'], payload: deflate.sublist(0, deflate.length - 1)),
      _zip(['a.png'], payload: [...deflate, 0xff]),
    ]) {
      archive = bad;
      await expectLater(read((await list()).single), throwsFormatException);
    }
  });
  test('forged tiny DEFLATE declaration aborts streaming before CRC', () async {
    archive = _zip(['a.png'],
        payload: ZLibEncoder(raw: true).convert(Uint8List(16 * _mib + 1)));
    await expectLater(
        read((await list()).single),
        throwsA(isA<FormatException>().having(
            (e) => e.message, 'limit', contains('maximum uncompressed'))));
  });
}
