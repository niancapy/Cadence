import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import 'plugin_zip_core.dart';

typedef ArchiveRangeFetcher = Future<ArchiveRangeResult> Function({
  required Uri uri,
  required String rangeHeader,
  required Map<String, String> headers,
  required int maxBytes,
  required Duration timeout,
});

typedef ArchiveStreamFetcher = Future<int> Function({
  required Uri uri,
  required Map<String, String> headers,
  required int maxBytes,
  required Duration timeout,
  required Future<void> Function(List<int> chunk) onChunk,
});

class ArchiveRangeResult {
  const ArchiveRangeResult({
    required this.statusCode,
    required this.bytes,
    this.contentRange,
    this.totalLength,
    this.truncated = false,
  });
  final int statusCode;
  final Uint8List bytes;
  final String? contentRange;
  final int? totalLength;
  final bool truncated;
  bool get rangeUnsupported => statusCode == 200;

  int _check(int? start, int count, [int? expectedTotal]) {
    final parts = RegExp(r'^bytes (\d+)-(\d+)/(\d+)$', caseSensitive: false)
        .firstMatch(contentRange ?? '');
    final total = int.tryParse(parts?.group(3) ?? '');
    if (statusCode != 206 ||
        truncated ||
        total == null ||
        total <= 0 ||
        totalLength != null && totalLength != total ||
        expectedTotal != null && total != expectedTotal) {
      throw const FormatException('Invalid archive range response');
    }
    final first = start ?? max(0, total - count);
    if (first >= total ||
        bytes.length != min(count, total - first) ||
        int.tryParse(parts!.group(1)!) != first ||
        int.tryParse(parts.group(2)!) != first + bytes.length - 1) {
      throw const FormatException('Unexpected archive byte range');
    }
    return total;
  }
}

const _suffix = 65558;
const _archiveLimit = 128 * 1024 * 1024;
const _cacheLimit = 256 * 1024 * 1024;
typedef _Index = ({String key, int total, List<PluginZipEntry> entries});
String _hash(String value) => sha256.convert(utf8.encode(value)).toString();
String _partition(String repo, String id) => _hash(jsonEncode([repo, id]));

/// Both fetchers must enforce the host's public URL and redirect policy.
/// An injected cacheRoot must be a dedicated, disposable directory.
class PluginArchiveService {
  PluginArchiveService({
    required this.rangeFetcher,
    required this.streamFetcher,
    Directory? cacheRoot,
    this.core = const PluginZipCore(),
  }) : _root = cacheRoot;

  final ArchiveRangeFetcher rangeFetcher;
  final ArchiveStreamFetcher streamFetcher;
  final PluginZipCore core;
  Directory? _root;
  bool _disposed = false;
  final _generations = <String, Object>{};
  Completer<void>? _tail;
  int _nextTemp = 0;
  int _free = 0;

  // Bound retained CD metadata to one chapter. After a switch, revalidate the
  // page against its CD instead of trusting JS to supply the descriptor bit.
  _Index? _index;

  void Function() _guard(String partition) {
    if (_disposed) throw StateError('Archive service disposed');
    final token = _generations.putIfAbsent(partition, Object.new);
    return () {
      if (!identical(_generations[partition], token)) {
        throw StateError('Archive source cleared');
      }
    };
  }

  // Serialize only disk operations. Revocation never waits for the next packet.
  Future<T> _disk<T>(Future<T> Function() operation) async {
    final previous = _tail;
    final done = _tail = Completer<void>();
    try {
      if (previous != null) await previous.future;
      return await operation();
    } finally {
      if (identical(done, _tail)) _tail = null;
      done.complete();
    }
  }

  Future<T?> _cached<T>(String key, void Function() check,
          Future<T> Function(RandomAccessFile) read) =>
      _disk(() async {
        check();
        if (_root == null) return null;
        final file = File('${_root!.path}/$key');
        if (!await file.exists()) return null;
        final input = await file.open();
        try {
          final result = await read(input);
          await file.setLastModified(DateTime.now());
          return result;
        } finally {
          await input.close();
        }
      });

  Future<List<PluginZipEntry>> _localDirectory(
      RandomAccessFile input, int total) async {
    if (total > _archiveLimit) {
      throw const FormatException('Archive exceeds cache limit');
    }
    Future<Uint8List> read(int start, int length) async {
      await input.setPosition(start);
      return input.read(length);
    }

    final count = min(total, _suffix);
    return core.imageEntries(await read(total - count, count), total, read);
  }

  Future<List<PluginZipEntry>> listRemoteEntries({
    required String repoUrl,
    required String pluginId,
    required Uri uri,
    Map<String, String> headers = const {},
    Duration timeout = const Duration(seconds: 15),
  }) async {
    final partition = _partition(repoUrl, pluginId);
    final check = _guard(partition);
    final key = '$partition/${_hash(uri.toString())}.zip';
    final index = await _load(key, check, uri, headers, timeout);
    check();
    return index.entries;
  }

  Future<_Index> _load(String key, void Function() check, Uri uri,
      Map<String, String> headers, Duration timeout) async {
    late int total;
    var entries = await _cached(key, check, (file) async {
      total = await file.length();
      return _localDirectory(file, total);
    });
    check();
    if (entries == null) {
      final probe = await rangeFetcher(
          uri: uri,
          rangeHeader: 'bytes=-$_suffix',
          headers: headers,
          maxBytes: _suffix,
          timeout: timeout);
      check();
      if (probe.rangeUnsupported) {
        final cached =
            await _download(key, check, probe, uri, headers, timeout);
        total = cached.total;
        entries = cached.entries;
      } else {
        total = probe._check(null, _suffix);
        entries = await core.imageEntries(
            probe.bytes, total, _reader(uri, headers, timeout, total, check));
      }
    }
    check();
    return _index = (key: key, total: total, entries: entries);
  }

  ZipRangeReader _reader(Uri uri, Map<String, String> headers, Duration timeout,
          int total, void Function() check) =>
      (start, count) async {
        check();
        final result = await rangeFetcher(
            uri: uri,
            headers: headers,
            timeout: timeout,
            rangeHeader: 'bytes=$start-${start + count - 1}',
            maxBytes: count);
        check();
        result._check(start, count, total);
        return result.bytes;
      };

  Future<Uint8List> extractPageBytes({
    required String repoUrl,
    required String pluginId,
    required Uri uri,
    required PluginZipEntry entry,
    Map<String, String> headers = const {},
    Duration timeout = const Duration(seconds: 15),
  }) async {
    final partition = _partition(repoUrl, pluginId);
    final check = _guard(partition);
    final key = '$partition/${_hash(uri.toString())}.zip';
    var index = _index;
    if (index == null || index.key != key) {
      index = await _load(key, check, uri, headers, timeout);
      check();
    }
    final page = index.entries.firstWhere(entry.matches,
        orElse: () =>
            throw const FormatException('Page not present in ZIP directory'));
    final local = await _cached(key, check, (file) async {
      await file.setPosition(page.offset);
      final prefix = await file.read(30);
      final tail = await file.read(page.bytesNeeded(prefix) - 30);
      return (BytesBuilder(copy: false)
            ..add(prefix)
            ..add(tail))
          .takeBytes();
    });
    check();
    if (local != null) return core.extract(local, page);

    final read = _reader(uri, headers, timeout, index.total, check);
    final first =
        await read(page.offset, page.lfhAllowance + page.compressedSize);
    check();
    final needed = page.bytesNeeded(first);
    if (needed <= first.length) return core.extract(first, page);
    final rest = await read(page.offset + first.length, needed - first.length);
    check();
    return core.extract(
        (BytesBuilder(copy: false)
              ..add(first)
              ..add(rest))
            .takeBytes(),
        page);
  }

  // _free is a conservative lower bound. Recount only under pressure, including
  // in-flight temporary files in the budget but never evicting those files.
  Future<void> _reserve(int count) async {
    if (count > _free) {
      final files = <({File file, FileStat stat})>[];
      var available = _cacheLimit;
      await for (final item
          in _root!.list(recursive: true, followLinks: false)) {
        if (item is! File) continue;
        final stat = await item.stat();
        available -= stat.size;
        if (item.path.endsWith('.zip')) files.add((file: item, stat: stat));
      }
      files.sort((a, b) => a.stat.modified.compareTo(b.stat.modified));
      for (final item in files) {
        if (available >= count) break;
        await item.file.delete();
        available += item.stat.size;
      }
      if (available < count) throw const FormatException('Archive cache full');
      _free = available;
    }
    _free -= count;
  }

  Future<({int total, List<PluginZipEntry> entries})> _download(
      String key,
      void Function() check,
      ArchiveRangeResult probe,
      Uri uri,
      Map<String, String> headers,
      Duration timeout) async {
    if ((probe.totalLength ?? 0) > _archiveLimit ||
        probe.bytes.length > _archiveLimit) {
      throw const FormatException('Archive exceeds cache limit');
    }
    final target = await _disk(() async {
      check();
      _root ??= await Directory.systemTemp.createTemp('cadence-archive-');
      final file = File('${_root!.path}/$key');
      await file.parent.create(recursive: true);
      return file;
    });
    final temp = File('${target.path}.${_nextTemp++}.part');
    var count = 0;
    Future<void> add(List<int> chunk) => _disk(() async {
          check();
          if (chunk.length > _archiveLimit - count) {
            throw const FormatException('Archive exceeds cache limit');
          }
          await _reserve(chunk.length);
          await temp.writeAsBytes(chunk, mode: FileMode.append);
          count += chunk.length;
        });
    try {
      check();
      if (!probe.truncated &&
          probe.bytes.isNotEmpty &&
          (probe.totalLength == null ||
              probe.totalLength == probe.bytes.length)) {
        await add(probe.bytes);
      } else {
        final received = await streamFetcher(
            uri: uri,
            headers: headers,
            maxBytes: _archiveLimit,
            timeout: timeout,
            onChunk: add);
        if (received != count) {
          throw const FormatException('Incomplete archive download');
        }
      }
      if (count == 0 ||
          probe.totalLength != null && count != probe.totalLength) {
        throw const FormatException('Unexpected archive size');
      }
      return await _disk(() async {
        check();
        final input = await temp.open();
        final List<PluginZipEntry> entries;
        try {
          entries = await _localDirectory(input, count);
        } finally {
          await input.close();
        }
        check();
        await temp.rename(target.path);
        return (total: count, entries: entries);
      });
    } finally {
      await _disk(() async {
        if (await temp.exists()) await temp.delete();
      });
    }
  }

  Future<void> clearSourcePartition(String repoUrl, String pluginId) {
    final partition = _partition(repoUrl, pluginId);
    _generations.remove(partition);
    if (_index?.key.startsWith('$partition/') ?? false) _index = null;
    return _disk(() async {
      if (_root == null) return;
      final directory = Directory('${_root!.path}/$partition');
      if (await directory.exists()) await directory.delete(recursive: true);
    });
  }

  Future<void> clearAll() {
    _generations.clear();
    _index = null;
    return _disk(() async {
      final root = _root;
      if (root != null && await root.exists()) {
        await root.delete(recursive: true);
      }
      _free = 0;
    });
  }

  Future<void> dispose() {
    _disposed = true;
    return clearAll();
  }
}
