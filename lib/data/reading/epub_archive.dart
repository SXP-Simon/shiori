import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:file_selector_platform_interface/file_selector_platform_interface.dart';

/// Categories of EPUB archive validation and parsing errors.
enum EpubErrorKind {
  tooLarge,
  tooManyEntries,
  entryTooLarge,
  zipBomb,
  unsafePath,
  entityAttack,
  encrypted,
  unsupportedCompression,
  corruptArchive,
  missingContainer,
  invalidOpf,
  noChapters,
  pickerFailed,
}

/// Safe structured exception for local EPUB loading and parsing failures.
class EpubException implements Exception {
  const EpubException(this.kind);

  final EpubErrorKind kind;

  @override
  String toString() => 'EpubException($kind)';
}

/// Injectable file picker for local `.epub` documents with bounded byte reads.
class EpubPicker {
  const EpubPicker._();

  static const int maxArchiveBytes = 24 * 1024 * 1024;
  static const _types = XTypeGroup(
    label: 'EPUB',
    extensions: ['epub'],
    mimeTypes: ['application/epub+zip'],
    uniformTypeIdentifiers: ['org.idpf.epub-container'],
  );

  /// Picks an EPUB file and reads at most [limit] bytes, returning null if canceled.
  static Future<Uint8List?> pick({int limit = maxArchiveBytes}) async {
    try {
      final file = await FileSelectorPlatform.instance.openFile(
        acceptedTypeGroups: const [_types],
      );
      if (file == null) return null;
      if (await file.length() > limit) {
        throw const EpubException(EpubErrorKind.tooLarge);
      }
      final builder = BytesBuilder(copy: false);
      await for (final chunk in file.openRead()) {
        if (builder.length + chunk.length > limit) {
          throw const EpubException(EpubErrorKind.tooLarge);
        }
        builder.add(chunk);
      }
      return builder.takeBytes();
    } on EpubException {
      rethrow;
    } catch (_) {
      throw const EpubException(EpubErrorKind.pickerFailed);
    }
  }
}

/// Rejects `<!DOCTYPE` and `<!ENTITY` declarations (including null-byte tricks).
void assertSafeXmlBytes(Uint8List bytes) {
  if (bytes.contains(0)) {
    throw const EpubException(EpubErrorKind.entityAttack);
  }
  final text = utf8.decode(bytes, allowMalformed: false);
  assertSafeXml(text);
}

/// Rejects XML/XHTML documents containing DTD or entity expansion declarations.
void assertSafeXml(String xml) {
  if (xml.contains('\u0000')) {
    throw const EpubException(EpubErrorKind.entityAttack);
  }
  if (RegExp(r'<!\s*(doctype|entity)\b', caseSensitive: false).hasMatch(xml)) {
    throw const EpubException(EpubErrorKind.entityAttack);
  }
}

/// Strictly validates a raw ZIP entry path inside an EPUB container.
String normalizeEpubEntryPath(String raw) {
  if (raw.isEmpty ||
      raw.contains('\u0000') ||
      raw.contains('\\') ||
      raw.startsWith('/') ||
      RegExp(r'[\x00-\x1f\x7f]').hasMatch(raw) ||
      RegExp(r'^[A-Za-z]:').hasMatch(raw)) {
    throw const EpubException(EpubErrorKind.unsafePath);
  }
  final trimmed = raw.endsWith('/') ? raw.substring(0, raw.length - 1) : raw;
  if (trimmed.isEmpty) return '';
  final segments = trimmed.split('/');
  for (final segment in segments) {
    if (segment.isEmpty || segment == '.' || segment == '..') {
      throw const EpubException(EpubErrorKind.unsafePath);
    }
  }
  return segments.join('/');
}

/// Resolves [relativeHref] against [basePath] inside the EPUB root, rejecting
/// URL schemes, backslashes, absolute paths, and `..` escaping above root.
String? resolveEpubPath(String basePath, String relativeHref) {
  final stripped = relativeHref.split('#').first.split('?').first.trim();
  if (stripped.isEmpty) return basePath;
  if (stripped.contains('://') ||
      stripped.startsWith('/') ||
      stripped.startsWith('\\') ||
      stripped.contains('\\') ||
      stripped.contains('\u0000') ||
      RegExp(r'^[A-Za-z]:').hasMatch(stripped)) {
    return null;
  }
  final String decoded;
  try {
    decoded = Uri.decodeComponent(stripped);
  } on ArgumentError {
    return null;
  }
  if (decoded.contains('\u0000') ||
      decoded.contains('\\') ||
      decoded.startsWith('/') ||
      RegExp(r'[\x00-\x1f\x7f]').hasMatch(decoded) ||
      RegExp(r'^[A-Za-z]:').hasMatch(decoded)) {
    return null;
  }

  final parts = <String>[];
  final slashIndex = basePath.lastIndexOf('/');
  if (slashIndex > 0) {
    parts.addAll(basePath.substring(0, slashIndex).split('/'));
  }
  for (final segment in decoded.split('/')) {
    if (segment.isEmpty || segment == '.') continue;
    if (segment == '..') {
      if (parts.isEmpty) return null;
      parts.removeLast();
    } else {
      parts.add(segment);
    }
  }
  if (parts.isEmpty) return null;
  return parts.join('/');
}

class _ZipEntry {
  const _ZipEntry({
    required this.name,
    required this.method,
    required this.compressedSize,
    required this.uncompressedSize,
    required this.localHeaderOffset,
  });

  final String name;
  final int method;
  final int compressedSize;
  final int uncompressedSize;
  final int localHeaderOffset;
}

class _BoundedSink implements Sink<List<int>> {
  _BoundedSink({required this.limit, required this.onExceeded});

  final int limit;
  final EpubErrorKind Function(int attempted) onExceeded;
  final BytesBuilder _builder = BytesBuilder(copy: false);
  bool _failed = false;

  Uint8List takeBytes() => _builder.takeBytes();

  @override
  void add(List<int> data) {
    if (_failed) return;
    final attempted = _builder.length + data.length;
    if (attempted > limit) {
      _failed = true;
      throw EpubException(onExceeded(attempted));
    }
    _builder.add(data);
  }

  @override
  void close() {}
}

/// Pure-Dart bounded, zip-slip and zip-bomb resistant ZIP reader for EPUB files.
class EpubArchive {
  EpubArchive._({
    required Uint8List bytes,
    required this.digest,
    required Map<String, _ZipEntry> entries,
    required this.maxEntryBytes,
    required this.maxCompressionRatio,
    required this.ratioFloorBytes,
  }) : _bytes = bytes,
       _data = ByteData.sublistView(bytes),
       _entries = entries;

  static const int defaultMaxArchiveBytes = 24 * 1024 * 1024;
  static const int defaultMaxEntries = 2048;
  static const int defaultMaxEntryBytes = 4 * 1024 * 1024;
  static const int defaultMaxCompressionRatio = 100;
  static const int defaultRatioFloorBytes = 16 * 1024;

  static const int _eocdSig = 0x06054b50;
  static const int _centralSig = 0x02014b50;
  static const int _localSig = 0x04034b50;

  final Uint8List _bytes;
  final ByteData _data;
  final Map<String, _ZipEntry> _entries;

  /// Lowercase SHA-256 hex digest of the raw EPUB archive bytes.
  final String digest;
  final int maxEntryBytes;
  final int maxCompressionRatio;
  final int ratioFloorBytes;

  Iterable<String> get entryNames => _entries.keys;

  bool contains(String path) => _entries.containsKey(path);

  /// Parses and indexes ZIP central directory entries with strict safety caps.
  factory EpubArchive.open(
    Uint8List bytes, {
    int maxArchiveBytes = defaultMaxArchiveBytes,
    int maxEntries = defaultMaxEntries,
    int maxEntryBytes = defaultMaxEntryBytes,
    int maxCompressionRatio = defaultMaxCompressionRatio,
    int ratioFloorBytes = defaultRatioFloorBytes,
  }) {
    if (bytes.length > maxArchiveBytes) {
      throw const EpubException(EpubErrorKind.tooLarge);
    }
    if (bytes.length < 22) {
      throw const EpubException(EpubErrorKind.corruptArchive);
    }
    final data = ByteData.sublistView(bytes);
    final eocdOffset = _findEocd(data, bytes.length);
    if (eocdOffset < 0) {
      throw const EpubException(EpubErrorKind.corruptArchive);
    }

    final diskNo = data.getUint16(eocdOffset + 4, Endian.little);
    final cdDiskNo = data.getUint16(eocdOffset + 6, Endian.little);
    final diskEntries = data.getUint16(eocdOffset + 8, Endian.little);
    final totalEntries = data.getUint16(eocdOffset + 10, Endian.little);
    final cdSize = data.getUint32(eocdOffset + 12, Endian.little);
    final cdOffset = data.getUint32(eocdOffset + 16, Endian.little);

    if (diskNo != 0 ||
        cdDiskNo != 0 ||
        diskEntries != totalEntries ||
        totalEntries == 0xFFFF ||
        cdSize == 0xFFFFFFFF ||
        cdOffset == 0xFFFFFFFF) {
      throw const EpubException(EpubErrorKind.corruptArchive);
    }
    if (totalEntries > maxEntries) {
      throw const EpubException(EpubErrorKind.tooManyEntries);
    }
    if (cdOffset + cdSize > eocdOffset) {
      throw const EpubException(EpubErrorKind.corruptArchive);
    }

    final entries = <String, _ZipEntry>{};
    var cursor = cdOffset;
    for (var i = 0; i < totalEntries; i++) {
      if (cursor + 46 > cdOffset + cdSize) {
        throw const EpubException(EpubErrorKind.corruptArchive);
      }
      final sig = data.getUint32(cursor, Endian.little);
      if (sig != _centralSig) {
        throw const EpubException(EpubErrorKind.corruptArchive);
      }
      final gpFlag = data.getUint16(cursor + 8, Endian.little);
      final method = data.getUint16(cursor + 10, Endian.little);
      final compressedSize = data.getUint32(cursor + 20, Endian.little);
      final uncompressedSize = data.getUint32(cursor + 24, Endian.little);
      final nameLen = data.getUint16(cursor + 28, Endian.little);
      final extraLen = data.getUint16(cursor + 30, Endian.little);
      final commentLen = data.getUint16(cursor + 32, Endian.little);
      final localHeaderOffset = data.getUint32(cursor + 42, Endian.little);

      if ((gpFlag & 0x1) != 0) {
        throw const EpubException(EpubErrorKind.encrypted);
      }
      if (method != 0 && method != 8) {
        throw const EpubException(EpubErrorKind.unsupportedCompression);
      }
      if (cursor + 46 + nameLen + extraLen + commentLen > cdOffset + cdSize) {
        throw const EpubException(EpubErrorKind.corruptArchive);
      }

      final nameBytes = bytes.sublist(cursor + 46, cursor + 46 + nameLen);
      final rawName = utf8.decode(nameBytes, allowMalformed: false);
      cursor += 46 + nameLen + extraLen + commentLen;

      final isDir = rawName.endsWith('/');
      final normalized = normalizeEpubEntryPath(rawName);
      if (isDir || normalized.isEmpty) continue;

      if (entries.containsKey(normalized)) {
        throw const EpubException(EpubErrorKind.unsafePath);
      }
      if (uncompressedSize > maxEntryBytes) {
        throw const EpubException(EpubErrorKind.entryTooLarge);
      }
      if (uncompressedSize > ratioFloorBytes &&
          (compressedSize == 0 ||
              uncompressedSize > compressedSize * maxCompressionRatio)) {
        throw const EpubException(EpubErrorKind.zipBomb);
      }
      if (localHeaderOffset + 30 > cdOffset) {
        throw const EpubException(EpubErrorKind.corruptArchive);
      }

      entries[normalized] = _ZipEntry(
        name: normalized,
        method: method,
        compressedSize: compressedSize,
        uncompressedSize: uncompressedSize,
        localHeaderOffset: localHeaderOffset,
      );
    }

    final digest = sha256.convert(bytes).toString();
    return EpubArchive._(
      bytes: bytes,
      digest: digest,
      entries: entries,
      maxEntryBytes: maxEntryBytes,
      maxCompressionRatio: maxCompressionRatio,
      ratioFloorBytes: ratioFloorBytes,
    );
  }

  /// Decompresses [path] with streaming bounds checking against entry size and
  /// compression-ratio zip bombs (even if headers lie about uncompressed size).
  Uint8List? readBytes(String path) {
    final entry = _entries[path];
    if (entry == null) return null;

    final offset = entry.localHeaderOffset;
    if (_data.getUint32(offset, Endian.little) != _localSig) {
      throw const EpubException(EpubErrorKind.corruptArchive);
    }
    final localMethod = _data.getUint16(offset + 8, Endian.little);
    if (localMethod != entry.method) {
      throw const EpubException(EpubErrorKind.corruptArchive);
    }
    final localNameLen = _data.getUint16(offset + 26, Endian.little);
    final localExtraLen = _data.getUint16(offset + 28, Endian.little);
    final dataStart = offset + 30 + localNameLen + localExtraLen;
    final dataEnd = dataStart + entry.compressedSize;
    if (dataEnd > _bytes.length || dataStart < offset + 30) {
      throw const EpubException(EpubErrorKind.corruptArchive);
    }

    final slice = Uint8List.sublistView(_bytes, dataStart, dataEnd);
    if (entry.method == 0) {
      if (slice.length > maxEntryBytes) {
        throw const EpubException(EpubErrorKind.entryTooLarge);
      }
      if (slice.length != entry.uncompressedSize) {
        throw const EpubException(EpubErrorKind.corruptArchive);
      }
      return Uint8List.fromList(slice);
    }

    // Raw DEFLATE with streaming ceiling so forged headers cannot exhaust RAM.
    final ratioCap = entry.compressedSize == 0
        ? 0
        : entry.compressedSize * maxCompressionRatio;
    final effectiveRatioCap = ratioCap < ratioFloorBytes
        ? ratioFloorBytes
        : ratioCap;
    final hardLimit = effectiveRatioCap < maxEntryBytes
        ? effectiveRatioCap
        : maxEntryBytes;

    final sink = _BoundedSink(
      limit: hardLimit,
      onExceeded: (attempted) => attempted > maxEntryBytes
          ? EpubErrorKind.entryTooLarge
          : EpubErrorKind.zipBomb,
    );
    try {
      final converter = ZLibCodec(
        raw: true,
      ).decoder.startChunkedConversion(sink);
      converter.add(slice);
      converter.close();
      return sink.takeBytes();
    } on EpubException {
      rethrow;
    } on FormatException {
      throw const EpubException(EpubErrorKind.corruptArchive);
    } on FileSystemException {
      throw const EpubException(EpubErrorKind.corruptArchive);
    }
  }

  /// Reads an XML/XHTML entry after blocking DTD/entity expansion attacks.
  String? readSafeXml(String path) {
    final bytes = readBytes(path);
    if (bytes == null) return null;
    assertSafeXmlBytes(bytes);
    return utf8.decode(bytes, allowMalformed: false);
  }

  static int _findEocd(ByteData data, int length) {
    final minOffset = length - (22 + 65535);
    final stop = minOffset > 0 ? minOffset : 0;
    for (var i = length - 22; i >= stop; i--) {
      if (data.getUint32(i, Endian.little) == _eocdSig) {
        final commentLen = data.getUint16(i + 20, Endian.little);
        if (i + 22 + commentLen == length) return i;
      }
    }
    return -1;
  }
}
