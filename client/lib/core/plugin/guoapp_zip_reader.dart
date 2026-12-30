import 'dart:typed_data';

import 'plugin_zip_core.dart';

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

    const core = PluginZipCore(
      maxEntries: maxEntries,
      maxDirectoryBytes: maxArchiveBytes,
    );
    PluginZipEntry? manifestEntry;
    PluginZipEntry? mainJsEntry;
    for (final entry in core.moduleEntries(zipBytes)) {
      final segments = entry.name.split('/');
      final baseName = segments.last;
      if (baseName != 'manifest.json' && baseName != 'main.js') {
        continue;
      }
      if (segments.length > 2) {
        throw const FormatException(
          'Nested manifest.json or main.js exceeds allowed directory depth',
        );
      }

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

    if (manifestEntry == null || mainJsEntry == null) {
      throw const FormatException(
        'ZIP archive must contain both manifest.json and main.js',
      );
    }
    String parent(PluginZipEntry entry) =>
        entry.name.substring(0, entry.name.lastIndexOf('/') + 1);
    if (parent(manifestEntry) != parent(mainJsEntry)) {
      throw const FormatException(
        'manifest.json and main.js must reside in the same directory',
      );
    }

    Uint8List extract(PluginZipEntry entry, int limit) {
      if (entry.offset > zipBytes.length) {
        throw const FormatException('ZIP Local File Header out of bounds');
      }
      return core.extract(Uint8List.sublistView(zipBytes, entry.offset), entry,
          moduleLimit: limit);
    }

    return (
      manifestBytes: extract(manifestEntry, maxManifestBytes),
      mainJsBytes: extract(mainJsEntry, maxMainJsBytes),
    );
  }
}
