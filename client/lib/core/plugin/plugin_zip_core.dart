import 'dart:convert';
import 'dart:io';
import 'dart:math' show max, min;
import 'dart:typed_data';

const _sigEocd = 0x06054b50;
const _sigZip64Locator = 0x07064b50;
const _sigCentralDir = 0x02014b50;
const _sigLocalHeader = 0x04034b50;
const _sigDataDescriptor = 0x08074b50;

const _methodStored = 0;
const _methodDeflate = 8;

const _inflateChunkSize = 16 * 1024;

final _controlChars = RegExp(r'[\x00-\x1f\x7f]');
final _drivePrefix = RegExp(r'^[A-Za-z]:');

final Uint32List _crc32Table = () {
  final table = Uint32List(256);
  for (var i = 0; i < 256; i++) {
    var c = i;
    for (var k = 0; k < 8; k++) {
      c = (c & 1) != 0 ? (0xedb88320 ^ (c >>> 1)) : (c >>> 1);
    }
    table[i] = c;
  }
  return table;
}();

int _computeCrc32(Uint8List bytes) {
  var crc = 0xffffffff;
  for (var i = 0; i < bytes.length; i++) {
    crc = _crc32Table[(crc ^ bytes[i]) & 0xff] ^ (crc >>> 8);
  }
  return (crc ^ 0xffffffff) & 0xffffffff;
}

class _BoundedSink implements Sink<List<int>> {
  _BoundedSink(this.maxBytes);

  final int maxBytes;
  final BytesBuilder bytes = BytesBuilder(copy: false);

  @override
  void add(List<int> data) {
    if (bytes.length + data.length > maxBytes) {
      throw const FormatException(
          'ZIP entry exceeds maximum uncompressed size');
    }
    bytes.add(data);
  }

  @override
  void close() {}
}

const _max32 = 0xffffffff;
const _maxPage = 16 * 1024 * 1024;
const _maxHeader = 65536;
final _image =
    RegExp(r'\.(jpe?g|png|webp|gif|avif|bmp)$', caseSensitive: false);

extension on ByteData {
  int u16(int i) => getUint16(i, Endian.little);
  int u32(int i) => getUint32(i, Endian.little);
  int u64(int i) {
    final value = getUint64(i, Endian.little);
    if (value < 0) throw const FormatException('Invalid ZIP64 integer');
    return value;
  }
}

class PluginZipEntry {
  const PluginZipEntry._({
    required this.name,
    required this.offset,
    required this.compressedSize,
    required this.uncompressedSize,
    required this.method,
    required this.crc32,
    required this.lfhAllowance,
    bool descriptor = false,
    bool wide = false,
    int directoryOffset = 0,
    int ordinal = 0,
  })  : _descriptor = descriptor,
        _wide = wide,
        _directoryOffset = directoryOffset,
        _ordinal = ordinal;

  final String name;
  final int offset;
  final int compressedSize;
  final int uncompressedSize;
  final int method;
  final int crc32;
  final int lfhAllowance;

  // These come only from a trusted directory read, never from the JS page table.
  final bool _descriptor;
  final bool _wide;
  final int _directoryOffset;
  final int _ordinal;

  Map<String, Object?> toJson() => {
        'name': name,
        'offset': offset,
        'compressedSize': compressedSize,
        'uncompressedSize': uncompressedSize,
        'method': method,
        'crc32': crc32,
        'lfhAllowance': lfhAllowance,
      };

  static PluginZipEntry fromJson(Map<String, Object?> json) {
    if (json
        case {
          'name': final String name,
          'offset': final int offset,
          'compressedSize': final int compressedSize,
          'uncompressedSize': final int uncompressedSize,
          'method': final int method,
          'crc32': final int crc32,
          'lfhAllowance': final int lfhAllowance,
        } when json.length == 7) {
      _validateSafePath(name);
      if (_image.hasMatch(name) &&
          !name.startsWith('__MACOSX/') &&
          offset >= 0 &&
          offset <= 0x7fffffffffffffff - _maxHeader - compressedSize &&
          compressedSize > 0 &&
          compressedSize <= _maxPage &&
          uncompressedSize > 0 &&
          uncompressedSize <= _maxPage &&
          (method == 8 || method == 0 && compressedSize == uncompressedSize) &&
          crc32 >= 0 &&
          crc32 <= _max32 &&
          lfhAllowance >= 30 &&
          lfhAllowance <= _maxHeader &&
          utf8.encode(name).length <= lfhAllowance - 30) {
        return PluginZipEntry._(
            name: name,
            offset: offset,
            compressedSize: compressedSize,
            uncompressedSize: uncompressedSize,
            method: method,
            crc32: crc32,
            lfhAllowance: lfhAllowance);
      }
    }
    throw const FormatException('Invalid archive entry');
  }

  bool matches(PluginZipEntry other) =>
      name == other.name &&
      offset == other.offset &&
      compressedSize == other.compressedSize &&
      uncompressedSize == other.uncompressedSize &&
      method == other.method &&
      crc32 == other.crc32 &&
      lfhAllowance == other.lfhAllowance;

  /// Size of the LFH, payload and possible signed descriptor, clipped at the CD.
  int bytesNeeded(Uint8List prefix) {
    if (prefix.length < 30 ||
        ByteData.sublistView(prefix).u32(0) != _sigLocalHeader) {
      throw const FormatException('Invalid ZIP Local File Header signature');
    }
    final view = ByteData.sublistView(prefix);
    final header = 30 + view.u16(26) + view.u16(28);
    if (header > _maxHeader ||
        header + compressedSize > _directoryOffset - offset) {
      throw const FormatException('ZIP entry data out of bounds');
    }
    return min(_directoryOffset - offset,
        header + compressedSize + (_descriptor ? (_wide ? 24 : 16) : 0));
  }
}

typedef _Directory = ({int offset, int size, int count});
typedef ZipRangeReader = Future<Uint8List> Function(int offset, int length);

class PluginZipCore {
  const PluginZipCore({
    this.maxDirectoryBytes = 4 * 1024 * 1024,
    this.maxEntries = 2048,
    this.maxTotalBytes = 512 * 1024 * 1024,
    this.maxCompressedBytes = _maxPage,
    this.maxUncompressedBytes = _maxPage,
  });

  final int maxDirectoryBytes;
  final int maxEntries;
  final int maxTotalBytes;
  final int maxCompressedBytes;
  final int maxUncompressedBytes;

  _Directory _check(_Directory cd, int end) {
    if (cd.count <= 0 ||
        cd.count > maxEntries ||
        cd.size < 46 * cd.count ||
        cd.size > maxDirectoryBytes ||
        cd.offset > end - cd.size) {
      throw const FormatException(
          'Invalid ZIP Central Directory bounds or count');
    }
    return cd;
  }

  static int _findEocd(ByteData view) {
    final length = view.lengthInBytes;
    final minOffset = max(0, length - 22 - 65535);
    for (var offset = length - 22; offset >= minOffset; offset--) {
      if (view.u32(offset) == _sigEocd &&
          offset + 22 + view.u16(offset + 20) == length) {
        if (view.u16(offset + 4) != 0 ||
            view.u16(offset + 6) != 0 ||
            view.u16(offset + 8) != view.u16(offset + 10)) {
          throw const FormatException(
              'Multi-disk ZIP archives are not supported');
        }
        return offset;
      }
    }
    throw const FormatException('Missing ZIP End of Central Directory');
  }

  static _Directory _classic(ByteData view, int end) => (
        offset: view.u32(end + 16),
        size: view.u32(end + 12),
        count: view.u16(end + 10)
      );

  static bool _sentinel(_Directory cd) =>
      cd.offset == _max32 || cd.size == _max32 || cd.count == 0xffff;

  /// Local modules retain their original classic-only ZIP policy.
  List<PluginZipEntry> moduleEntries(Uint8List bytes) {
    final view = ByteData.sublistView(bytes);
    final end = _findEocd(view);
    final cd = _classic(view, end);
    if (_sentinel(cd) || end >= 20 && view.u32(end - 20) == _sigZip64Locator) {
      throw const FormatException('ZIP64 archives are not supported');
    }
    _check(cd, end);
    return _entries(
        Uint8List.sublistView(bytes, cd.offset, cd.offset + cd.size), cd,
        module: true);
  }

  /// Fetch only missing records. A maximal comment can push even the locator
  /// outside the initial suffix, and a ZIP64 end record may have an extension.
  Future<List<PluginZipEntry>> imageEntries(
      Uint8List tail, int total, ZipRangeReader read) async {
    final view = ByteData.sublistView(tail);
    final end = _findEocd(view);
    final base = total - tail.length;
    Future<Uint8List> slice(int offset, int size) async {
      if (offset < 0 || offset > total - size) {
        throw const FormatException('Invalid ZIP range');
      }
      if (offset >= base) {
        return Uint8List.sublistView(tail, offset - base, offset - base + size);
      }
      final bytes = await read(offset, size);
      if (bytes.length != size) {
        throw const FormatException('Truncated ZIP range');
      }
      return bytes;
    }

    var cd = _classic(view, end);
    var boundary = base + end;
    final locatorAt = boundary - 20;
    final locator =
        locatorAt < 0 ? null : ByteData.sublistView(await slice(locatorAt, 20));
    if (locator != null && locator.u32(0) == _sigZip64Locator) {
      final offset = locator.u64(8);
      if (locator.u32(4) != 0 ||
          locator.u32(16) != 1 ||
          offset > locatorAt - 56) {
        throw const FormatException('Invalid ZIP64 locator');
      }
      final record = ByteData.sublistView(await slice(offset, 56));
      if (record.u32(0) != 0x06064b50 ||
          record.u64(4) != locatorAt - offset - 12 ||
          record.u32(16) != 0 ||
          record.u32(20) != 0 ||
          record.u64(24) != record.u64(32)) {
        throw const FormatException('Invalid ZIP64 end record');
      }
      final wide =
          (count: record.u64(32), size: record.u64(40), offset: record.u64(48));
      if (cd.count != 0xffff && cd.count != wide.count ||
          cd.size != _max32 && cd.size != wide.size ||
          cd.offset != _max32 && cd.offset != wide.offset) {
        throw const FormatException('Inconsistent ZIP64 directory');
      }
      cd = wide;
      boundary = offset;
    } else if (_sentinel(cd)) {
      throw const FormatException('Missing ZIP64 locator');
    }
    _check(cd, boundary);
    final entries =
        _entries(await slice(cd.offset, cd.size), cd, module: false);
    entries.sort((a, b) {
      final order = a.name.toLowerCase().compareTo(b.name.toLowerCase());
      return order != 0 ? order : a._ordinal.compareTo(b._ordinal);
    });
    return List.unmodifiable(entries);
  }

  List<PluginZipEntry> _entries(Uint8List bytes, _Directory cd,
      {required bool module}) {
    final view = ByteData.sublistView(bytes);
    final seen = <String>{};
    final entries = <PluginZipEntry>[];
    var total = 0;
    var pos = 0;
    for (var i = 0; i < cd.count; i++) {
      if (pos + 46 > bytes.length || view.u32(pos) != _sigCentralDir) {
        throw const FormatException('Invalid ZIP Central Directory entry');
      }
      final flags = view.u16(pos + 8);
      final method = view.u16(pos + 10);
      final crc = view.u32(pos + 16);
      final nameLen = view.u16(pos + 28);
      final extraLen = view.u16(pos + 30);
      final extra = pos + 46 + nameLen;
      final next = extra + extraLen + view.u16(pos + 32);
      if (next > bytes.length ||
          flags & 0x41 != 0 ||
          view.u16(pos + 34) != 0 ||
          view.u32(pos + 38) & 0xf0000000 == 0xa0000000) {
        throw const FormatException(
            'Unsafe or invalid ZIP Central Directory entry');
      }
      final name = utf8.decode(Uint8List.sublistView(bytes, pos + 46, extra));
      final segments = _validateSafePath(name);
      if (!seen.add(segments.join('/'))) {
        throw const FormatException('Duplicate entry in ZIP archive');
      }
      final sizes = _sizes(view, extra, extraLen, view.u32(pos + 24),
          view.u32(pos + 20), view.u32(pos + 42), module);
      pos = next;
      if (!module && method != _methodStored && method != _methodDeflate) {
        throw const FormatException('Unsupported ZIP compression method');
      }
      if (name.endsWith('/') || segments.first == '__MACOSX') continue;
      if (!module) {
        if (!_image.hasMatch(name)) continue;
        if (sizes.offset > cd.offset - 30 - nameLen ||
            sizes.compressed > cd.offset - sizes.offset - 30 - nameLen ||
            sizes.compressed <= 0 ||
            sizes.compressed > maxCompressedBytes ||
            sizes.plain <= 0 ||
            sizes.plain > maxUncompressedBytes ||
            sizes.plain > maxTotalBytes - total ||
            method == 0 && sizes.plain != sizes.compressed) {
          throw const FormatException('ZIP image exceeds archive bounds');
        }
        total += sizes.plain;
      }
      entries.add(PluginZipEntry._(
          name: name,
          offset: sizes.offset,
          compressedSize: sizes.compressed,
          uncompressedSize: sizes.plain,
          method: method,
          crc32: crc,
          lfhAllowance: min(_maxHeader, 30 + nameLen + extraLen + 512),
          descriptor: flags & 8 != 0,
          wide: sizes.wide,
          directoryOffset: cd.offset,
          ordinal: i));
    }
    if (pos != bytes.length) {
      throw const FormatException(
          'Corrupt ZIP Central Directory trailing data');
    }
    return entries;
  }

  // Extra 0x0001 contains only sentinel fields, in uncompressed/compressed/offset order.
  static ({int plain, int compressed, int offset, bool wide}) _sizes(
      ByteData view,
      int start,
      int length,
      int plain,
      int compressed,
      int offset,
      bool module) {
    final wide = plain == _max32 || compressed == _max32;
    if (!wide && offset != _max32) {
      return (
        plain: plain,
        compressed: compressed,
        offset: offset,
        wide: false
      );
    }
    if (module) throw const FormatException('ZIP64 entries are not supported');
    final end = start + length;
    while (start + 4 <= end) {
      final tag = view.u16(start);
      final next = start + 4 + view.u16(start + 2);
      if (next > end) break;
      if (tag == 1) {
        var cursor = start + 4;
        int resolve(int value) {
          if (value != _max32) return value;
          if (cursor + 8 > next) {
            throw const FormatException('Truncated ZIP64 field');
          }
          cursor += 8;
          return view.u64(cursor - 8);
        }

        final actualPlain = resolve(plain);
        final actualCompressed = resolve(compressed);
        return (
          plain: actualPlain,
          compressed: actualCompressed,
          offset: resolve(offset),
          wide: wide
        );
      }
      start = next;
    }
    throw const FormatException('Missing ZIP64 extra field');
  }

  Uint8List extract(Uint8List zipBytes, PluginZipEntry entry,
      {int? moduleLimit}) {
    final view = ByteData.sublistView(zipBytes);
    final maxBytes = moduleLimit ?? maxUncompressedBytes;
    final cdOffset =
        min(zipBytes.length, entry._directoryOffset - entry.offset);
    if (entry.uncompressedSize == 0 || entry.uncompressedSize > maxBytes) {
      throw const FormatException('ZIP entry uncompressed size out of bounds');
    }
    if (entry.method != _methodStored && entry.method != _methodDeflate) {
      throw const FormatException('Unsupported ZIP compression method');
    }

    const offset = 0;
    if (offset + 30 > cdOffset) {
      throw const FormatException('ZIP Local File Header out of bounds');
    }
    if (view.getUint32(offset, Endian.little) != _sigLocalHeader) {
      throw const FormatException('Invalid ZIP Local File Header signature');
    }

    final lfhFlags = view.getUint16(offset + 6, Endian.little);
    final lfhMethod = view.getUint16(offset + 8, Endian.little);
    final lfhCrc32 = view.getUint32(offset + 14, Endian.little);
    final lfhCompSize = view.getUint32(offset + 18, Endian.little);
    final lfhUncompSize = view.getUint32(offset + 22, Endian.little);
    final lfhNameLen = view.getUint16(offset + 26, Endian.little);
    final lfhExtraLen = view.getUint16(offset + 28, Endian.little);

    if ((lfhFlags & 0x0001) != 0 || (lfhFlags & 0x0040) != 0) {
      throw const FormatException('Encrypted ZIP entry not allowed');
    }
    if (lfhMethod != entry.method) {
      throw const FormatException('ZIP Local File Header method mismatch');
    }

    final lfhHasDataDescriptor = (lfhFlags & 0x0008) != 0;
    final cdHasDataDescriptor = entry._descriptor;
    if (lfhHasDataDescriptor != cdHasDataDescriptor) {
      throw const FormatException('ZIP Local File Header flags mismatch');
    }
    if (lfhHasDataDescriptor) {
      if (lfhCrc32 != 0 || lfhCompSize != 0 || lfhUncompSize != 0) {
        throw const FormatException(
          'ZIP Local File Header with bit 3 must zero CRC and sizes',
        );
      }
    }
    const nameStart = 30;
    final dataStart = nameStart + lfhNameLen + lfhExtraLen;
    final dataEnd = dataStart + entry.compressedSize;
    if ((moduleLimit == null && dataStart > _maxHeader) ||
        dataStart > cdOffset ||
        dataEnd > cdOffset) {
      throw const FormatException('ZIP entry data out of bounds');
    }

    if (lfhHasDataDescriptor) {
      var p = dataEnd;
      final width = entry._wide ? 8 : 4;
      if (p + 4 <= cdOffset && view.u32(p) == _sigDataDescriptor) p += 4;
      if (p + 4 + 2 * width > cdOffset ||
          view.u32(p) != entry.crc32 ||
          (entry._wide ? view.u64(p + 4) : view.u32(p + 4)) !=
              entry.compressedSize ||
          (entry._wide ? view.u64(p + 12) : view.u32(p + 8)) !=
              entry.uncompressedSize) {
        throw const FormatException('ZIP Data Descriptor metadata mismatch');
      }
    } else {
      final sizes = _sizes(view, nameStart + lfhNameLen, lfhExtraLen,
          lfhUncompSize, lfhCompSize, 0, moduleLimit != null);
      if (lfhCrc32 != entry.crc32 ||
          sizes.compressed != entry.compressedSize ||
          sizes.plain != entry.uncompressedSize) {
        throw const FormatException('ZIP Local File Header metadata mismatch');
      }
    }

    final lfhNameBytes =
        Uint8List.sublistView(zipBytes, nameStart, nameStart + lfhNameLen);
    final String lfhName;
    try {
      lfhName = utf8.decode(lfhNameBytes);
    } on FormatException {
      throw const FormatException('Invalid UTF-8 ZIP Local File Header name');
    }
    if (lfhName != entry.name) {
      throw const FormatException('ZIP Local File Header filename mismatch');
    }

    final Uint8List output;
    if (entry.method == _methodStored) {
      if (entry.compressedSize != entry.uncompressedSize ||
          entry.compressedSize > maxBytes) {
        throw const FormatException('Corrupt stored ZIP entry size');
      }
      output = zipBytes.sublist(dataStart, dataEnd);
    } else {
      output = _inflateBounded(
        zipBytes,
        dataStart: dataStart,
        dataEnd: dataEnd,
        maxBytes: entry.uncompressedSize,
      );
    }

    if (output.length != entry.uncompressedSize) {
      throw const FormatException('ZIP entry decompressed size mismatch');
    }
    if (_computeCrc32(output) != entry.crc32) {
      throw const FormatException('ZIP entry CRC-32 mismatch');
    }
    return output;
  }

  static Uint8List _inflateBounded(
    Uint8List zipBytes, {
    required int dataStart,
    required int dataEnd,
    required int maxBytes,
  }) {
    if (dataEnd <= dataStart) {
      throw const FormatException('Empty DEFLATE stream in ZIP entry');
    }
    final sink = _BoundedSink(max(3, maxBytes));
    try {
      final decoder =
          ZLibDecoder(raw: true, gzip: true).startChunkedConversion(sink);
      for (var cursor = dataStart;
          cursor < dataEnd;
          cursor += _inflateChunkSize) {
        final end = min(cursor + _inflateChunkSize, dataEnd);
        decoder.add(Uint8List.sublistView(zipBytes, cursor, end));
      }
      final result = sink.bytes.takeBytes();
      // Verify clean DEFLATE end-of-block boundary (dart:io accepts truncated
      // streams on close without throwing).
      final marker =
          ZLibEncoder(raw: true, gzip: false).convert(const [1, 2, 3]);
      decoder.add(marker);
      decoder.close();
      if (sink.bytes.takeBytes() case [1, 2, 3]) {
        return result;
      }
      throw const FormatException('Truncated or corrupt DEFLATE stream');
    } on FormatException {
      rethrow;
    } on IOException {
      throw const FormatException('Corrupt DEFLATE stream in ZIP entry');
    }
  }
}

List<String> _validateSafePath(String rawName) {
  if (rawName.isEmpty ||
      _controlChars.hasMatch(rawName) ||
      rawName.contains('\\') ||
      rawName.startsWith('/') ||
      _drivePrefix.hasMatch(rawName)) {
    throw const FormatException('Unsafe ZIP entry path');
  }
  final normalized = rawName.endsWith('/')
      ? rawName.substring(0, rawName.length - 1)
      : rawName;
  if (normalized.isEmpty) {
    throw const FormatException('Unsafe ZIP entry path');
  }
  final segments = normalized.split('/');
  for (final segment in segments) {
    if (segment.isEmpty ||
        segment == '.' ||
        segment == '..' ||
        _drivePrefix.hasMatch(segment)) {
      throw const FormatException('Zip-Slip path traversal rejected');
    }
  }
  return segments;
}
