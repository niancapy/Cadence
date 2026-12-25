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
      throw const FormatException('ZIP entry exceeds maximum uncompressed size');
    }
    bytes.add(data);
  }

  @override
  void close() {}
}

class _CdEntry {
  const _CdEntry({
    required this.rawName,
    required this.parentDir,
    required this.baseName,
    required this.flags,
    required this.method,
    required this.crc32,
    required this.compressedSize,
    required this.uncompressedSize,
    required this.localHeaderOffset,
  });

  final String rawName;
  final String parentDir;
  final String baseName;
  final int flags;
  final int method;
  final int crc32;
  final int compressedSize;
  final int uncompressedSize;
  final int localHeaderOffset;
}

class GuoappZipReader {
  static const int maxArchiveBytes = 8 * 1024 * 1024;
  static const int maxEntries = 128;
  static const int maxManifestBytes = 64 * 1024;
  static const int maxMainJsBytes = 4 * 1024 * 1024;

  /// Pure-Dart ZIP extractor (Stored + DEFLATE via ZLibDecoder(raw: true)).
  /// Enforces CRC32, Zip-Slip, entry limit, and streaming Zip-Bomb limits.
  static ({Uint8List manifestBytes, Uint8List mainJsBytes}) extractModule(
    Uint8List zipBytes,
  ) {
    if (zipBytes.length < 22 || zipBytes.length > maxArchiveBytes) {
      throw const FormatException('Invalid ZIP archive size');
    }

    final view = ByteData.sublistView(zipBytes);
    final eocdOffset = _findEocd(view, zipBytes.length);
    if (eocdOffset < 0) {
      throw const FormatException('Missing ZIP End of Central Directory');
    }

    // Reject ZIP64 locator immediately preceding EOCD.
    if (eocdOffset >= 20 &&
        view.getUint32(eocdOffset - 20, Endian.little) == _sigZip64Locator) {
      throw const FormatException('ZIP64 archives are not supported');
    }

    final diskNumber = view.getUint16(eocdOffset + 4, Endian.little);
    final cdDiskNumber = view.getUint16(eocdOffset + 6, Endian.little);
    final entriesOnDisk = view.getUint16(eocdOffset + 8, Endian.little);
    final totalEntries = view.getUint16(eocdOffset + 10, Endian.little);
    final cdSize = view.getUint32(eocdOffset + 12, Endian.little);
    final cdOffset = view.getUint32(eocdOffset + 16, Endian.little);

    if (diskNumber != 0 ||
        cdDiskNumber != 0 ||
        entriesOnDisk != totalEntries) {
      throw const FormatException('Multi-disk ZIP archives are not supported');
    }
    if (totalEntries == 0xffff ||
        cdSize == 0xffffffff ||
        cdOffset == 0xffffffff) {
      throw const FormatException('ZIP64 archives are not supported');
    }
    if (totalEntries == 0 || totalEntries > maxEntries) {
      throw const FormatException('ZIP entry count out of allowed range');
    }
    if (cdOffset + cdSize > eocdOffset) {
      throw const FormatException('Corrupt ZIP Central Directory bounds');
    }

    _CdEntry? manifestEntry;
    _CdEntry? mainJsEntry;
    final seenPaths = <String>{};

    var pos = cdOffset;
    final cdEnd = cdOffset + cdSize;
    for (var i = 0; i < totalEntries; i++) {
      if (pos + 46 > cdEnd) {
        throw const FormatException('Truncated ZIP Central Directory entry');
      }
      if (view.getUint32(pos, Endian.little) != _sigCentralDir) {
        throw const FormatException('Invalid ZIP Central Directory signature');
      }

      final flags = view.getUint16(pos + 8, Endian.little);
      final method = view.getUint16(pos + 10, Endian.little);
      final crc32 = view.getUint32(pos + 16, Endian.little);
      final compressedSize = view.getUint32(pos + 20, Endian.little);
      final uncompressedSize = view.getUint32(pos + 24, Endian.little);
      final nameLen = view.getUint16(pos + 28, Endian.little);
      final extraLen = view.getUint16(pos + 30, Endian.little);
      final commentLen = view.getUint16(pos + 32, Endian.little);
      final externalAttrs = view.getUint32(pos + 38, Endian.little);
      final localHeaderOffset = view.getUint32(pos + 42, Endian.little);

      final nextPos = pos + 46 + nameLen + extraLen + commentLen;
      if (nextPos > cdEnd) {
        throw const FormatException('ZIP Central Directory entry out of bounds');
      }

      if (compressedSize == 0xffffffff ||
          uncompressedSize == 0xffffffff ||
          localHeaderOffset == 0xffffffff) {
        throw const FormatException('ZIP64 entries are not supported');
      }
      if ((flags & 0x0001) != 0 || (flags & 0x0040) != 0) {
        throw const FormatException('Encrypted ZIP entries are not allowed');
      }

      // Reject Unix symbolic links (S_IFLNK = 0o120000 = 0xA000).
      final unixMode = (externalAttrs >>> 16) & 0xffff;
      if ((unixMode & 0xf000) == 0xa000) {
        throw const FormatException('Symbolic links in ZIP are not allowed');
      }

      final nameBytes = Uint8List.sublistView(zipBytes, pos + 46, pos + 46 + nameLen);
      final String rawName;
      try {
        rawName = utf8.decode(nameBytes);
      } on FormatException {
        throw const FormatException('Invalid UTF-8 ZIP entry filename');
      }

      final segments = _validateSafePath(rawName);
      final normalizedPath = segments.join('/');
      if (!seenPaths.add(normalizedPath)) {
        throw const FormatException('Duplicate entry in ZIP archive');
      }
      final isDirectory = rawName.endsWith('/');

      pos = nextPos;

      if (isDirectory || segments.first == '__MACOSX') {
        continue;
      }

      final baseName = segments.last;
      if (baseName != 'manifest.json' && baseName != 'main.js') {
        continue;
      }
      if (segments.length > 2) {
        throw const FormatException(
          'Nested manifest.json or main.js exceeds allowed directory depth',
        );
      }

      final parentDir = segments.length == 2 ? segments.first : '';
      final entry = _CdEntry(
        rawName: rawName,
        parentDir: parentDir,
        baseName: baseName,
        flags: flags,
        method: method,
        crc32: crc32,
        compressedSize: compressedSize,
        uncompressedSize: uncompressedSize,
        localHeaderOffset: localHeaderOffset,
      );

      if (baseName == 'manifest.json') {
        if (manifestEntry != null) {
          throw const FormatException('Duplicate manifest.json in ZIP archive');
        }
        manifestEntry = entry;
      } else {
        if (mainJsEntry != null) {
          throw const FormatException('Duplicate main.js in ZIP archive');
        }
        mainJsEntry = entry;
      }
    }

    if (pos != cdEnd) {
      throw const FormatException('Corrupt ZIP Central Directory trailing data');
    }

    if (manifestEntry == null || mainJsEntry == null) {
      throw const FormatException(
        'ZIP archive must contain both manifest.json and main.js',
      );
    }
    if (manifestEntry.parentDir != mainJsEntry.parentDir) {
      throw const FormatException(
        'manifest.json and main.js must reside in the same directory',
      );
    }

    final manifestBytes = _extractEntry(
      zipBytes,
      view,
      manifestEntry,
      cdOffset: cdOffset,
      maxBytes: maxManifestBytes,
    );
    final mainJsBytes = _extractEntry(
      zipBytes,
      view,
      mainJsEntry,
      cdOffset: cdOffset,
      maxBytes: maxMainJsBytes,
    );

    return (manifestBytes: manifestBytes, mainJsBytes: mainJsBytes);
  }

  static int _findEocd(ByteData view, int length) {
    final minOffset = max(0, length - 22 - 65535);
    for (var offset = length - 22; offset >= minOffset; offset--) {
      if (view.getUint32(offset, Endian.little) == _sigEocd) {
        final commentLength = view.getUint16(offset + 20, Endian.little);
        if (offset + 22 + commentLength == length) {
          return offset;
        }
      }
    }
    return -1;
  }

  static List<String> _validateSafePath(String rawName) {
    if (rawName.isEmpty ||
        _controlChars.hasMatch(rawName) ||
        rawName.contains('\\') ||
        rawName.startsWith('/') ||
        _drivePrefix.hasMatch(rawName)) {
      throw const FormatException('Unsafe ZIP entry path');
    }
    final normalized =
        rawName.endsWith('/') ? rawName.substring(0, rawName.length - 1) : rawName;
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

  static Uint8List _extractEntry(
    Uint8List zipBytes,
    ByteData view,
    _CdEntry entry, {
    required int cdOffset,
    required int maxBytes,
  }) {
    if (entry.uncompressedSize == 0 || entry.uncompressedSize > maxBytes) {
      throw const FormatException('ZIP entry uncompressed size out of bounds');
    }
    if (entry.method != _methodStored && entry.method != _methodDeflate) {
      throw const FormatException('Unsupported ZIP compression method');
    }

    final offset = entry.localHeaderOffset;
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
    final cdHasDataDescriptor = (entry.flags & 0x0008) != 0;
    if (lfhHasDataDescriptor != cdHasDataDescriptor) {
      throw const FormatException('ZIP Local File Header flags mismatch');
    }
    if (lfhHasDataDescriptor) {
      if (lfhCrc32 != 0 || lfhCompSize != 0 || lfhUncompSize != 0) {
        throw const FormatException(
          'ZIP Local File Header with bit 3 must zero CRC and sizes',
        );
      }
    } else if (lfhCrc32 != entry.crc32 ||
        lfhCompSize != entry.compressedSize ||
        lfhUncompSize != entry.uncompressedSize) {
      throw const FormatException('ZIP Local File Header metadata mismatch');
    }

    final nameStart = offset + 30;
    final dataStart = nameStart + lfhNameLen + lfhExtraLen;
    final dataEnd = dataStart + entry.compressedSize;
    if (dataStart > cdOffset || dataEnd > cdOffset) {
      throw const FormatException('ZIP entry data out of bounds');
    }

    if (lfhHasDataDescriptor) {
      if (dataEnd + 12 > cdOffset) {
        throw const FormatException('Truncated ZIP Data Descriptor');
      }
      final int ddCrc32;
      final int ddCompSize;
      final int ddUncompSize;
      if (dataEnd + 16 <= cdOffset &&
          view.getUint32(dataEnd, Endian.little) == _sigDataDescriptor) {
        ddCrc32 = view.getUint32(dataEnd + 4, Endian.little);
        ddCompSize = view.getUint32(dataEnd + 8, Endian.little);
        ddUncompSize = view.getUint32(dataEnd + 12, Endian.little);
      } else {
        ddCrc32 = view.getUint32(dataEnd, Endian.little);
        ddCompSize = view.getUint32(dataEnd + 4, Endian.little);
        ddUncompSize = view.getUint32(dataEnd + 8, Endian.little);
      }
      if (ddCrc32 != entry.crc32 ||
          ddCompSize != entry.compressedSize ||
          ddUncompSize != entry.uncompressedSize) {
        throw const FormatException('ZIP Data Descriptor metadata mismatch');
      }
    }

    final lfhNameBytes = Uint8List.sublistView(zipBytes, nameStart, nameStart + lfhNameLen);
    final String lfhName;
    try {
      lfhName = utf8.decode(lfhNameBytes);
    } on FormatException {
      throw const FormatException('Invalid UTF-8 ZIP Local File Header name');
    }
    if (lfhName != entry.rawName) {
      throw const FormatException('ZIP Local File Header filename mismatch');
    }

    final Uint8List output;
    if (entry.method == _methodStored) {
      if (entry.compressedSize != entry.uncompressedSize ||
          entry.compressedSize > maxBytes) {
        throw const FormatException('Corrupt stored ZIP entry size');
      }
      output = Uint8List.fromList(zipBytes.sublist(dataStart, dataEnd));
    } else {
      output = _inflateBounded(
        zipBytes,
        dataStart: dataStart,
        dataEnd: dataEnd,
        maxBytes: maxBytes,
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
    final sink = _BoundedSink(maxBytes);
    try {
      final decoder =
          ZLibDecoder(raw: true, gzip: true).startChunkedConversion(sink);
      for (var cursor = dataStart; cursor < dataEnd; cursor += _inflateChunkSize) {
        final end = min(cursor + _inflateChunkSize, dataEnd);
        decoder.add(Uint8List.sublistView(zipBytes, cursor, end));
      }
      final result = sink.bytes.takeBytes();
      // Verify clean DEFLATE end-of-block boundary (dart:io accepts truncated
      // streams on close without throwing).
      final marker = ZLibEncoder(raw: true, gzip: false).convert(const [1, 2, 3]);
      decoder.add(marker);
      decoder.close();
      if (sink.bytes.takeBytes() case [1, 2, 3]) {
        return result;
      }
      throw const FormatException('Truncated or corrupt DEFLATE stream');
    } on FormatException {
      rethrow;
    } on Object {
      throw const FormatException('Corrupt DEFLATE stream in ZIP entry');
    }
  }
}
