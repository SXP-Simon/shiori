import 'dart:convert';
import 'dart:io' show ZLibCodec;
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:file_selector_platform_interface/file_selector_platform_interface.dart';

enum CbzErrorKind {
  tooLarge,
  invalidArchive,
  tooManyEntries,
  unsafePath,
  zipBomb,
  encrypted,
  unsupportedMethod,
  empty,
  corruptEntry,
  pickerFailed,
}

class CbzException implements Exception {
  const CbzException(this.kind, this.zhMessage, this.enMessage);

  final CbzErrorKind kind;
  final String zhMessage;
  final String enMessage;

  String localized(bool isChinese) => isChinese ? zhMessage : enMessage;

  @override
  String toString() => enMessage;
}

class CbzEntry {
  const CbzEntry({
    required this.path,
    required this.compressionMethod,
    required this.crc32,
    required this.compressedSize,
    required this.uncompressedSize,
    required this.localHeaderOffset,
  });

  final String path;
  final int compressionMethod;
  final int crc32;
  final int compressedSize;
  final int uncompressedSize;
  final int localHeaderOffset;

  String get fileName {
    final slash = path.lastIndexOf('/');
    return slash == -1 ? path : path.substring(slash + 1);
  }
}

/// Pure-Dart, bounded CBZ/ZIP comic archive reader (zero extra dependencies).
///
/// Parses the ZIP Central Directory, validates entry paths and compression
/// bounds before inflating, sorts image pages naturally, and exposes a SHA-256
/// digest for local resume tracking without persisting filesystem paths.
class CbzArchive {
  CbzArchive._({
    required this.digest,
    required this.label,
    required this.entries,
    required Uint8List bytes,
    required int centralDirectoryOffset,
  }) : _bytes = bytes,
       _centralDirectoryOffset = centralDirectoryOffset;

  static const int maxArchiveBytes = 48 * 1024 * 1024;
  static const int maxEntries = 1024;
  static const int maxEntryBytes = 16 * 1024 * 1024;
  static const int maxTotalInflatedBytes = 128 * 1024 * 1024;
  static const double maxCompressionRatio = 100.0;
  static const int _ratioCheckMinBytes = 64 * 1024;

  static const int _sigLocal = 0x04034b50;
  static const int _sigCentral = 0x02014b50;
  static const int _sigEocd = 0x06054b50;
  static const int _maxEocdSearch = 22 + 65535;
  static const Set<String> _imageExtensions = {
    '.jpg',
    '.jpeg',
    '.png',
    '.webp',
    '.gif',
  };

  static const XTypeGroup _cbzType = XTypeGroup(
    label: 'CBZ / ZIP',
    extensions: ['cbz', 'zip'],
    mimeTypes: ['application/vnd.comicbook+zip', 'application/zip'],
  );

  static final RegExp _digitOrText = RegExp(r'\d+|\D+');
  static final RegExp _windowsDrive = RegExp(r'^[A-Za-z]:');
  static final RegExp _controlChars = RegExp(r'[\x00-\x1f\x7f]');

  final String digest;
  final String label;
  final List<CbzEntry> entries;
  final Uint8List _bytes;
  final int _centralDirectoryOffset;

  int get pageCount => entries.length;
  int get archiveSize => _bytes.length;

  /// Opens a user-selected local CBZ archive with a strict 48 MiB read cap.
  /// Returns null when the picker dialog is cancelled.
  static Future<CbzArchive?> pickAndOpen() async {
    final XFile? file;
    try {
      file = await FileSelectorPlatform.instance.openFile(
        acceptedTypeGroups: const [_cbzType],
      );
    } catch (_) {
      throw const CbzException(
        CbzErrorKind.pickerFailed,
        '无法打开文件选择器',
        'Could not open the file picker.',
      );
    }
    if (file == null) return null;

    final int length;
    try {
      length = await file.length();
    } catch (_) {
      throw const CbzException(
        CbzErrorKind.pickerFailed,
        '无法读取所选文件信息',
        'Could not inspect the selected file.',
      );
    }
    if (length > maxArchiveBytes) {
      throw const CbzException(
        CbzErrorKind.tooLarge,
        '漫画压缩包超过 48 MiB 上限',
        'Archive exceeds the 48 MiB limit.',
      );
    }

    final builder = BytesBuilder(copy: false);
    try {
      await for (final chunk in file.openRead()) {
        if (builder.length + chunk.length > maxArchiveBytes) {
          throw const CbzException(
            CbzErrorKind.tooLarge,
            '漫画压缩包超过 48 MiB 上限',
            'Archive exceeds the 48 MiB limit.',
          );
        }
        builder.add(chunk);
      }
    } on CbzException {
      rethrow;
    } catch (_) {
      throw const CbzException(
        CbzErrorKind.pickerFailed,
        '读取漫画压缩包失败',
        'Could not read the selected archive.',
      );
    }
    return CbzArchive.fromBytes(
      builder.takeBytes(),
      label: file.name.isNotEmpty ? file.name : file.path,
    );
  }

  /// Parses an in-memory CBZ archive and validates all safety bounds.
  factory CbzArchive.fromBytes(Uint8List bytes, {String label = 'comic.cbz'}) {
    if (bytes.length > maxArchiveBytes) {
      throw const CbzException(
        CbzErrorKind.tooLarge,
        '漫画压缩包超过 48 MiB 上限',
        'Archive exceeds the 48 MiB limit.',
      );
    }
    if (bytes.length < 22) {
      throw const CbzException(
        CbzErrorKind.invalidArchive,
        '文件不是有效的 CBZ/ZIP 压缩包',
        'File is not a valid CBZ/ZIP archive.',
      );
    }

    final view = ByteData.sublistView(bytes);
    final eocdOffset = _findEocd(view, bytes.length);
    if (eocdOffset < 0) {
      throw const CbzException(
        CbzErrorKind.invalidArchive,
        '未找到有效的 ZIP 目录尾',
        'Missing ZIP End of Central Directory record.',
      );
    }

    final diskNo = view.getUint16(eocdOffset + 4, Endian.little);
    final cdDisk = view.getUint16(eocdOffset + 6, Endian.little);
    final diskEntries = view.getUint16(eocdOffset + 8, Endian.little);
    final totalEntries = view.getUint16(eocdOffset + 10, Endian.little);
    final cdSize = view.getUint32(eocdOffset + 12, Endian.little);
    final cdOffset = view.getUint32(eocdOffset + 16, Endian.little);
    final commentLength = view.getUint16(eocdOffset + 20, Endian.little);

    if (diskNo != 0 || cdDisk != 0 || diskEntries != totalEntries) {
      throw const CbzException(
        CbzErrorKind.invalidArchive,
        '不支持分卷 ZIP 压缩包',
        'Multi-disk ZIP archives are not supported.',
      );
    }
    if (totalEntries == 0xFFFF ||
        cdSize == 0xFFFFFFFF ||
        cdOffset == 0xFFFFFFFF) {
      throw const CbzException(
        CbzErrorKind.invalidArchive,
        '暂不支持 ZIP64 格式压缩包',
        'ZIP64 archives are not supported.',
      );
    }
    if (eocdOffset + 22 + commentLength > bytes.length ||
        cdOffset + cdSize > eocdOffset ||
        cdOffset > bytes.length) {
      throw const CbzException(
        CbzErrorKind.invalidArchive,
        'ZIP 目录偏移异常，无法安全读取',
        'ZIP Central Directory bounds are invalid.',
      );
    }
    if (totalEntries > maxEntries) {
      throw const CbzException(
        CbzErrorKind.tooManyEntries,
        '压缩包内条目数超过 1,024 上限',
        'Archive contains more than 1,024 entries.',
      );
    }

    final entries = <CbzEntry>[];
    final seenPaths = <String>{};
    var cursor = cdOffset;
    var totalInflated = 0;

    for (var i = 0; i < totalEntries; i++) {
      if (cursor + 46 > cdOffset + cdSize) {
        throw const CbzException(
          CbzErrorKind.invalidArchive,
          'ZIP 目录记录已损坏',
          'Truncated ZIP Central Directory entry.',
        );
      }
      if (view.getUint32(cursor, Endian.little) != _sigCentral) {
        throw const CbzException(
          CbzErrorKind.invalidArchive,
          'ZIP 目录签名不匹配',
          'Invalid ZIP Central Directory signature.',
        );
      }

      final versionMadeBy = view.getUint16(cursor + 4, Endian.little);
      final flags = view.getUint16(cursor + 8, Endian.little);
      final method = view.getUint16(cursor + 10, Endian.little);
      final crc32 = view.getUint32(cursor + 16, Endian.little);
      final compressedSize = view.getUint32(cursor + 20, Endian.little);
      final uncompressedSize = view.getUint32(cursor + 24, Endian.little);
      final nameLength = view.getUint16(cursor + 28, Endian.little);
      final extraLength = view.getUint16(cursor + 30, Endian.little);
      final entryCommentLength = view.getUint16(cursor + 32, Endian.little);
      final externalAttrs = view.getUint32(cursor + 38, Endian.little);
      final localHeaderOffset = view.getUint32(cursor + 42, Endian.little);

      final recordEnd =
          cursor + 46 + nameLength + extraLength + entryCommentLength;
      if (recordEnd > cdOffset + cdSize) {
        throw const CbzException(
          CbzErrorKind.invalidArchive,
          'ZIP 目录条目长度越界',
          'ZIP Central Directory entry extends past the directory.',
        );
      }

      final nameBytes = Uint8List.sublistView(
        bytes,
        cursor + 46,
        cursor + 46 + nameLength,
      );
      cursor = recordEnd;

      final isUnix = (versionMadeBy >> 8) == 3;
      if (isUnix && ((externalAttrs >> 16) & 0xF000) == 0xA000) {
        throw const CbzException(
          CbzErrorKind.unsafePath,
          '压缩包包含符号链接，已拒绝打开',
          'Archive contains a symbolic link and was rejected.',
        );
      }

      final rawName = _decodeEntryName(
        nameBytes,
        utf8Flag: (flags & 0x0800) != 0,
      );
      final normalized = validateAndNormalizePath(rawName);
      if (normalized == null) {
        // Directory or hidden __MACOSX / AppleDouble entry.
        continue;
      }

      if (!_isSupportedImage(normalized)) continue;

      if ((flags & 0x0001) != 0) {
        throw const CbzException(
          CbzErrorKind.encrypted,
          '暂不支持加密的漫画压缩包',
          'Encrypted CBZ archives are not supported.',
        );
      }
      if (method != 0 && method != 8) {
        throw const CbzException(
          CbzErrorKind.unsupportedMethod,
          '压缩包使用了不支持的压缩算法',
          'Archive uses an unsupported compression method.',
        );
      }
      if (compressedSize == 0xFFFFFFFF ||
          uncompressedSize == 0xFFFFFFFF ||
          localHeaderOffset == 0xFFFFFFFF) {
        throw const CbzException(
          CbzErrorKind.invalidArchive,
          '暂不支持 ZIP64 格式条目',
          'ZIP64 entries are not supported.',
        );
      }
      if (uncompressedSize > maxEntryBytes) {
        throw const CbzException(
          CbzErrorKind.zipBomb,
          '单页解压体积超过 16 MiB 上限',
          'Single page exceeds the 16 MiB uncompressed limit.',
        );
      }
      if (_exceedsRatio(compressedSize, uncompressedSize)) {
        throw const CbzException(
          CbzErrorKind.zipBomb,
          '检测到异常压缩率，已按安全策略拒绝',
          'Suspicious compression ratio detected; archive rejected.',
        );
      }
      totalInflated += uncompressedSize;
      if (totalInflated > maxTotalInflatedBytes) {
        throw const CbzException(
          CbzErrorKind.zipBomb,
          '压缩包总解压体积超出安全上限',
          'Total uncompressed size exceeds the archive safety limit.',
        );
      }
      if (!seenPaths.add(normalized.toLowerCase())) continue;

      entries.add(
        CbzEntry(
          path: normalized,
          compressionMethod: method,
          crc32: crc32,
          compressedSize: compressedSize,
          uncompressedSize: uncompressedSize,
          localHeaderOffset: localHeaderOffset,
        ),
      );
    }

    if (entries.isEmpty) {
      throw const CbzException(
        CbzErrorKind.empty,
        '压缩包内没有可阅读的图片页面',
        'No supported comic image pages were found in this archive.',
      );
    }

    entries.sort((a, b) => compareNaturalPaths(a.path, b.path));
    final safeLabel = _sanitizeLabel(label);
    final digest = sha256.convert(bytes).toString();

    return CbzArchive._(
      digest: digest,
      label: safeLabel,
      entries: List.unmodifiable(entries),
      bytes: bytes,
      centralDirectoryOffset: cdOffset,
    );
  }

  /// Extracts and verifies a single page's raw image bytes with strict size,
  /// compression-ratio, and CRC-32 guards.
  Uint8List extractPage(int index) {
    if (index < 0 || index >= entries.length) {
      throw RangeError.range(index, 0, entries.length - 1, 'index');
    }
    final entry = entries[index];
    final view = ByteData.sublistView(_bytes);
    final local = entry.localHeaderOffset;

    if (local + 30 > _centralDirectoryOffset) {
      throw const CbzException(
        CbzErrorKind.corruptEntry,
        '页面数据头位置异常',
        'Page local header offset is invalid.',
      );
    }
    if (view.getUint32(local, Endian.little) != _sigLocal) {
      throw const CbzException(
        CbzErrorKind.corruptEntry,
        '页面数据头签名错误',
        'Invalid local file header signature.',
      );
    }

    final localNameLength = view.getUint16(local + 26, Endian.little);
    final localExtraLength = view.getUint16(local + 28, Endian.little);
    final dataStart = local + 30 + localNameLength + localExtraLength;
    final dataEnd = dataStart + entry.compressedSize;
    if (dataStart < local + 30 || dataEnd > _centralDirectoryOffset) {
      throw const CbzException(
        CbzErrorKind.corruptEntry,
        '页面数据边界越界',
        'Page data extends beyond archive bounds.',
      );
    }

    final raw = Uint8List.sublistView(_bytes, dataStart, dataEnd);
    final Uint8List output;
    if (entry.compressionMethod == 0) {
      if (raw.length != entry.uncompressedSize) {
        throw const CbzException(
          CbzErrorKind.corruptEntry,
          '页面长度与目录记录不一致',
          'Stored page length does not match Central Directory.',
        );
      }
      output = Uint8List.fromList(raw);
    } else if (entry.compressionMethod == 8) {
      output = _inflateBounded(raw, entry);
    } else {
      throw const CbzException(
        CbzErrorKind.unsupportedMethod,
        '不支持该页面的压缩方式',
        'Unsupported compression method for this page.',
      );
    }

    if (output.length != entry.uncompressedSize) {
      throw const CbzException(
        CbzErrorKind.corruptEntry,
        '页面解压长度与记录不一致',
        'Inflated page size does not match Central Directory.',
      );
    }
    if (computeCrc32(output) != entry.crc32) {
      throw const CbzException(
        CbzErrorKind.corruptEntry,
        '页面校验失败（CRC-32 不匹配）',
        'Page integrity check failed (CRC-32 mismatch).',
      );
    }
    return output;
  }

  /// Validates and normalizes a ZIP entry path.
  ///
  /// Throws [CbzException] with [CbzErrorKind.unsafePath] for `..`, absolute
  /// paths, drive letters, backslashes, or control characters. Returns `null`
  /// for directories and hidden `__MACOSX/` or `._` metadata entries.
  static String? validateAndNormalizePath(String raw) {
    if (raw.isEmpty || _controlChars.hasMatch(raw)) {
      throw const CbzException(
        CbzErrorKind.unsafePath,
        '压缩包包含非法文件名字符',
        'Archive contains an entry with illegal characters.',
      );
    }
    if (raw.contains('\\') ||
        raw.startsWith('/') ||
        _windowsDrive.hasMatch(raw)) {
      throw const CbzException(
        CbzErrorKind.unsafePath,
        '压缩包包含绝对路径或反斜杠路径，已拒绝',
        'Archive contains an absolute path or backslash separator.',
      );
    }

    final isDir = raw.endsWith('/');
    final parts = raw.split('/');
    for (final segment in parts) {
      if (segment == '..') {
        throw const CbzException(
          CbzErrorKind.unsafePath,
          '压缩包包含越权路径（..），已拒绝',
          'Archive contains a path traversal entry (..).',
        );
      }
    }

    final cleaned = [
      for (final segment in parts)
        if (segment.isNotEmpty && segment != '.') segment,
    ];
    if (cleaned.isEmpty) return null;
    if (cleaned.first == '__MACOSX' || cleaned.last.startsWith('._')) {
      return null;
    }
    if (isDir) return null;
    return cleaned.join('/');
  }

  /// Natural numeric comparator so `page_2.jpg` sorts before `page_10.jpg`
  /// and `ch1_v2` sorts before `ch1_v10`.
  static int compareNaturalPaths(String a, String b) {
    final tokensA = _digitOrText.allMatches(a).map((m) => m.group(0)!).toList();
    final tokensB = _digitOrText.allMatches(b).map((m) => m.group(0)!).toList();
    final count = math.min(tokensA.length, tokensB.length);
    for (var i = 0; i < count; i++) {
      final ta = tokensA[i];
      final tb = tokensB[i];
      final numA = BigInt.tryParse(ta);
      final numB = BigInt.tryParse(tb);
      if (numA != null && numB != null) {
        final byValue = numA.compareTo(numB);
        if (byValue != 0) return byValue;
        final byLength = ta.length.compareTo(tb.length);
        if (byLength != 0) return byLength;
      } else {
        final byText = ta.toLowerCase().compareTo(tb.toLowerCase());
        if (byText != 0) return byText;
      }
    }
    final byTokens = tokensA.length.compareTo(tokensB.length);
    if (byTokens != 0) return byTokens;
    return a.compareTo(b);
  }

  /// Standard IEEE 802.3 CRC-32 checksum matching ZIP headers.
  static int computeCrc32(List<int> bytes) {
    var crc = 0xFFFFFFFF;
    for (final byte in bytes) {
      crc ^= byte;
      for (var bit = 0; bit < 8; bit++) {
        crc = (crc >> 1) ^ (crc.isOdd ? 0xEDB88320 : 0);
      }
    }
    return (crc ^ 0xFFFFFFFF) & 0xFFFFFFFF;
  }

  static Uint8List _inflateBounded(Uint8List compressed, CbzEntry entry) {
    final maxAllowed = math.min(
      maxEntryBytes,
      math.min(
        entry.uncompressedSize,
        entry.compressedSize == 0
            ? 0
            : math.max(
                _ratioCheckMinBytes,
                (entry.compressedSize * maxCompressionRatio).ceil(),
              ),
      ),
    );

    final builder = BytesBuilder(copy: false);
    final collector = _BoundedByteSink(builder, maxAllowed);
    try {
      final decoder = ZLibCodec(raw: true).decoder;
      final inputSink = decoder.startChunkedConversion(collector);
      inputSink.add(compressed);
      inputSink.close();
    } on CbzException {
      rethrow;
    } catch (_) {
      throw const CbzException(
        CbzErrorKind.corruptEntry,
        '页面解压失败，数据可能已损坏',
        'Failed to decompress page data.',
      );
    }
    return builder.takeBytes();
  }

  static int _findEocd(ByteData view, int length) {
    final minOffset = math.max(0, length - _maxEocdSearch);
    for (var i = length - 22; i >= minOffset; i--) {
      if (view.getUint32(i, Endian.little) == _sigEocd) {
        final commentLength = view.getUint16(i + 20, Endian.little);
        if (i + 22 + commentLength == length) return i;
      }
    }
    return -1;
  }

  static bool _exceedsRatio(int compressed, int uncompressed) {
    if (compressed == 0) return uncompressed > 0;
    if (uncompressed <= _ratioCheckMinBytes) return false;
    return uncompressed / compressed > maxCompressionRatio;
  }

  static bool _isSupportedImage(String path) {
    final dot = path.lastIndexOf('.');
    if (dot < 0) return false;
    return _imageExtensions.contains(path.substring(dot).toLowerCase());
  }

  static String _decodeEntryName(Uint8List bytes, {required bool utf8Flag}) {
    if (utf8Flag) {
      return utf8.decode(bytes, allowMalformed: false);
    }
    try {
      return utf8.decode(bytes, allowMalformed: false);
    } on FormatException {
      return latin1.decode(bytes);
    }
  }

  static String _sanitizeLabel(String raw) {
    final cleaned = raw.replaceAll('\\', '/').trim();
    final slash = cleaned.lastIndexOf('/');
    final base = slash == -1 ? cleaned : cleaned.substring(slash + 1);
    final safe = base.replaceAll(_controlChars, '').trim();
    if (safe.isEmpty) return 'comic.cbz';
    return safe.length <= 120 ? safe : safe.substring(0, 120);
  }
}

class _BoundedByteSink implements Sink<List<int>> {
  _BoundedByteSink(this._builder, this._limit);

  final BytesBuilder _builder;
  final int _limit;

  @override
  void add(List<int> data) {
    if (_builder.length + data.length > _limit) {
      throw const CbzException(
        CbzErrorKind.zipBomb,
        '解压结果超过安全上限，已中止',
        'Decompressed page exceeded safety limit; aborted.',
      );
    }
    _builder.add(data);
  }

  @override
  void close() {}
}
