import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show debugPrint, visibleForTesting;

import '../plugin/plugin_http.dart';
import '../plugin/plugin_image_transform.dart';
import 'comic_models.dart';

String _digest(List<Object?> fields) =>
    sha256.convert(utf8.encode(jsonEncode(fields))).toString();

/// Transform equality compares the complete immutable parameters in memory.
typedef ComicImageKey = ({
  String partition,
  String digest,
  PluginImageTransform? transform,
  bool diskAllowed,
});

ComicImageKey comicImageKey(
    ComicMedia? media, int? generation, ComicPageSource page) {
  final book = media?.book;
  final partition = _digest([book?.repoUrl, book?.pluginId]);
  final headers = <String, String>{
    for (final h in page.httpHeaders.entries) h.key.toLowerCase(): h.value,
  };
  final names = headers.keys.toList()..sort();
  final uri = Uri.tryParse(page.url);
  return (
    partition: partition,
    digest: _digest([
      partition,
      generation,
      book?.mediaId,
      media?.position.chapterId,
      page.index,
      page.url,
      if (page.archiveEntry != null) page.archiveEntry!.toJson(),
      for (final name in names) [name, headers[name]],
    ]),
    transform: page.imageTransform,
    diskAllowed: media != null &&
        uri != null &&
        (uri.scheme == 'http' || uri.scheme == 'https') &&
        uri.host.isNotEmpty &&
        uri.userInfo.isEmpty &&
        !hasPrivateImageHeaders(page.httpHeaders),
  );
}

/// A private temporary directory per reader. Registration counters are process
/// local, so an earlier process's files must never become readable on restart.
class ComicDiskImageCache {
  ComicDiskImageCache({
    this.maxBytes = 128 * 1024 * 1024,
    this.ttl = const Duration(hours: 6),
    this.now = DateTime.now,
  });

  final int maxBytes;
  final Duration ttl;
  final DateTime Function() now;
  Directory? _root;
  @visibleForTesting
  Directory? get directory => _root;
  final _entries = <ComicImageKey, ({DateTime expires, int bytes})>{};
  int _size = 0;
  Future<void> _tail = Future.value();

  Future<T?> _serial<T>(Future<T> Function() operation) async {
    final previous = _tail;
    final done = Completer<void>();
    _tail = done.future;
    try {
      await previous;
      return await operation();
    } on FileSystemException catch (error) {
      // The OS may reclaim temporary storage during a read or write.
      debugPrint('漫画临时缓存不可用 (${error.osError?.errorCode})');
      return null;
    } finally {
      done.complete();
    }
  }

  File _file(ComicImageKey key) =>
      File('${_root!.path}/${key.partition}/${key.digest}');

  Future<void> _remove(ComicImageKey key) async {
    final entry = _entries.remove(key);
    if (entry == null) return;
    _size -= entry.bytes;
    final file = _file(key);
    if (await file.exists()) await file.delete();
  }

  Future<Uint8List?> read(ComicImageKey key) => _serial<Uint8List?>(() async {
        final entry = _entries[key];
        if (entry == null) return null;
        final file = _file(key);
        if (!now().isBefore(entry.expires) ||
            !await file.exists() ||
            await file.length() != entry.bytes) {
          await _remove(key);
          return null;
        }
        final bytes = await file.readAsBytes();
        _entries.remove(key);
        _entries[key] = entry;
        return bytes;
      });

  Future<void> write(ComicImageKey key, Uint8List bytes,
          {required bool Function() current}) =>
      _serial(() async {
        if (!key.diskAllowed ||
            key.transform != null ||
            !current() ||
            bytes.length > maxBytes ||
            bytes.length > maxPluginImageBytes) {
          return;
        }
        final time = now();
        for (final item in _entries.entries.toList()) {
          if (item.key == key || !time.isBefore(item.value.expires)) {
            await _remove(item.key);
          }
        }
        while (_size + bytes.length > maxBytes) {
          await _remove(_entries.keys.first);
        }
        _root ??= await Directory.systemTemp.createTemp('cadence-comic-');
        final file = _file(key);
        await file.parent.create(recursive: true);
        final temp = File('${file.path}.tmp');
        try {
          await temp.writeAsBytes(bytes);
          if (!current()) return;
          // No await between the final authorization check and publication.
          temp.renameSync(file.path);
          _entries[key] = (expires: time.add(ttl), bytes: bytes.length);
          _size += bytes.length;
        } finally {
          if (await temp.exists()) await temp.delete();
        }
      });

  Future<void> remove(ComicImageKey key) => _serial(() => _remove(key));

  Future<void> clearPartition(String partition) => _serial(() async {
        if (_root == null) return;
        if (!_entries.keys.any((key) => key.partition == partition)) return;
        _entries.removeWhere((key, entry) {
          if (key.partition != partition) return false;
          _size -= entry.bytes;
          return true;
        });
        final dir = Directory('${_root!.path}/$partition');
        if (await dir.exists()) await dir.delete(recursive: true);
      });

  Future<void> clear() => _serial(() async {
        _entries.clear();
        _size = 0;
        final root = _root;
        _root = null;
        if (root != null && await root.exists()) {
          await root.delete(recursive: true);
        }
      });
}
