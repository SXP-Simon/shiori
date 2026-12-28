import 'dart:typed_data';

import 'package:archive/archive.dart';

/// Keep provider names, book contents and paths out of error reporting.
enum LocalArchiveFailure implements Exception {
  invalid,
  tooLarge,
  encrypted,
  unsupported,
}

/// A read-only, in-memory index for one user-selected EPUB or CBZ.
///
/// The caller owns [bytes] and must not change it while this index is in use.
/// Scan and read on a worker isolate. Only the requested entry is inflated.
/// No paths are resolved against the device's file system.
class LocalArchive {
  LocalArchive._(this._files) : entries = List.unmodifiable(_files.values);

  final Map<String, LocalArchiveEntry> _files;
  final List<LocalArchiveEntry> entries;

  LocalArchiveEntry? entry(String name) => _files[name];

  factory LocalArchive.open(
    Uint8List bytes, {
    required int maxBytes,
    required int maxEntryBytes,
    required int maxExpandedBytes,
    int maxEntries = 2048,
  }) => _guard(() {
    if (bytes.length > maxBytes) throw LocalArchiveFailure.tooLarge;
    final input = InputMemoryStream(bytes);
    final directory = ZipDirectory();
    final files = <String, LocalArchiveEntry>{};
    final names = <String>{};
    var count = 0;
    var remaining = maxExpandedBytes;
    var compressed = bytes.length;

    // ZipDecoder decodes symlink targets before its callback and merges
    // duplicate names. Inspect the directory one record at a time instead.
    for (final header in directory.headers(input, verify: true)) {
      if (++count > maxEntries) throw LocalArchiveFailure.tooLarge;
      final size = header.uncompressedSize;
      final packed = header.compressedSize;
      if (size < 0 || packed < 0 || packed > compressed) {
        throw LocalArchiveFailure.invalid;
      }
      if (size > maxEntryBytes || size > remaining) {
        throw LocalArchiveFailure.tooLarge;
      }
      remaining -= size;
      compressed -= packed;

      final name = header.filename;
      final type = (header.externalFileAttributes >> 16) & 0xf000;
      if (type != 0 && type != 0x4000 && type != 0x8000) {
        throw LocalArchiveFailure.unsupported;
      }
      final path = name.endsWith('/')
          ? name.substring(0, name.length - 1)
          : name;
      if (!_validPath(path) || !names.add(path)) {
        throw LocalArchiveFailure.invalid;
      }
      if (header.diskNumberStart != 0) throw LocalArchiveFailure.unsupported;
      final method = header.compressionMethod;
      _checkFlags(header.generalPurposeBitFlag, method);
      if (method != ZipFile.zipCompressionStore &&
          method != ZipFile.zipCompressionDeflate) {
        throw LocalArchiveFailure.unsupported;
      }

      // Check the local header as well. Never attempt to read encrypted data,
      // or trust a different size supplied by a trailing data descriptor.
      final file = header.file!;
      _checkFlags(file.flags, file.unsupportedMethod);
      final stored = method == ZipFile.zipCompressionStore;
      final expected = stored ? CompressionType.none : CompressionType.deflate;
      if (file.unsupportedMethod != null ||
          file.compressionMethod != expected ||
          file.uncompressedSize != size ||
          file.compressedSize != packed ||
          file.length != packed ||
          file.crc32 != header.crc32 ||
          (stored && size != packed)) {
        throw LocalArchiveFailure.invalid;
      }
      if (name.endsWith('/') ||
          type == 0x4000 ||
          header.externalFileAttributes & 0x10 != 0) {
        if (size != 0) throw LocalArchiveFailure.invalid;
        continue;
      }
      files[name] = LocalArchiveEntry._(
        name,
        size,
        stored,
        file.getRawContent(),
        header.crc32,
      );
    }
    if (directory.numberOfThisDisk != 0 ||
        directory.diskWithTheStartOfTheCentralDirectory != 0 ||
        directory.totalCentralDirectoryEntriesOnThisDisk != count) {
      throw LocalArchiveFailure.unsupported;
    }
    if (directory.totalCentralDirectoryEntries != count || files.isEmpty) {
      throw LocalArchiveFailure.invalid;
    }
    return LocalArchive._(files);
  });
}

class LocalArchiveEntry {
  const LocalArchiveEntry._(
    this.name,
    this.size,
    this.stored,
    this._data,
    this._crc,
  );

  final String name;
  final int size;
  final bool stored;
  final Uint8List _data;
  final int _crc;

  /// Returns a read-only view. A stored entry shares the original ZIP buffer.
  /// [maxBytes] can further restrict an individual resource, e.g. an OPF.
  Uint8List read({int? maxBytes}) => _guard(() {
    if (maxBytes != null && size > maxBytes) throw LocalArchiveFailure.tooLarge;
    final Uint8List bytes;
    if (stored) {
      bytes = _data;
    } else {
      // maxOutputSize caps the stream *before* each write. A false size
      // declaration therefore cannot make the output grow past our budget.
      final output = OutputMemoryStream(size: size);
      const ZLibDecoder().decodeStream(
        InputMemoryStream(_data),
        output,
        raw: true,
        throwOnError: true,
        maxOutputSize: size,
      );
      bytes = output.getBytes();
    }
    if (bytes.length != size || getCrc32(bytes) != _crc) {
      throw LocalArchiveFailure.invalid;
    }
    return bytes.asUnmodifiableView();
  });
}

final _unsafe = RegExp(r'[\\:\x00-\x1f\x7f-\x9f\u202a-\u202e\u2066-\u2069]');

bool _validPath(String path) =>
    path.length <= 1024 &&
    !_unsafe.hasMatch(path) &&
    path
        .split('/')
        .every((part) => part.trim().isNotEmpty && part != '.' && part != '..');

void _checkFlags(int flags, int? method) {
  // Traditional or strong encryption, masked headers, and WinZip AES.
  if (flags & 0x2041 != 0 || method == ZipFile.zipCompressionAexEncryption) {
    throw LocalArchiveFailure.encrypted;
  }
}

T _guard<T>(T Function() read) {
  try {
    return read();
  } on LocalArchiveFailure {
    rethrow;
  } on ArchiveLimitException {
    throw LocalArchiveFailure.tooLarge;
  } catch (_) {
    throw LocalArchiveFailure.invalid;
  }
}
