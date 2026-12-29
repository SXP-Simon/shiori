import 'package:flutter/foundation.dart' show Uint8List, compute;
import 'package:flutter/material.dart';
import 'package:shiori/data/reading/epub_book.dart';
import 'package:shiori/data/reading/local_book_picker.dart';
import 'package:shiori/data/reading/local_reading_store.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/ui/reading/cbz_reader_screen.dart';
import 'package:shiori/ui/reading/epub_reader_screen.dart';

// Sending the file to a second worker for its fingerprint can temporarily
// allocate another full copy, even when the text edition is small.
(EpubBook, LocalBookFingerprint) _readEpub(Uint8List bytes) =>
    (parseEpub(bytes), LocalBookFingerprint(bytes));

/// Open the selected bytes with one device-local position per file. Keep
/// addresses, paths and the original EPUB out of the reader route builder.
Future<Widget?> loadLocalReader(
  LocalBookFormat format,
  Future<Uint8List?> Function() read, {
  required bool Function() active,
}) async {
  final bytes = await read();
  if (!active() || bytes == null) return null;
  if (bytes.length > format.maxBytes) throw LocalBookPickFailure.tooLarge;
  if (format == LocalBookFormat.cbz) {
    final session = await LocalReadingStore.instance.open(format, bytes);
    return CbzReaderScreen(bytes: bytes, session: session);
  }
  final (book, fingerprint) = await compute(_readEpub, bytes);
  if (!active()) return null;
  final session = await LocalReadingStore.instance.openIdentified(
    format,
    fingerprint,
  );
  return EpubReaderScreen(book: book, session: session);
}

String localReaderError(
  BuildContext context,
  LocalBookFormat format,
  Object error,
) => switch (error) {
  LocalBookPickFailure.tooLarge => context.tr(
    '文件超过 ${format.maxBytes >> 20} MiB，请选择较小的版本。',
    'This file exceeds ${format.maxBytes >> 20} MiB. Choose a smaller edition.',
  ),
  EpubFailure.tooLarge => context.tr(
    '书内文档过大或过于复杂，请选择较小的版本。',
    'The book is too large or complex. Try a smaller edition.',
  ),
  EpubFailure.encrypted => context.tr(
    '无法打开加密书籍，请选择未加密的 EPUB。',
    'This book is encrypted. Choose a DRM-free EPUB.',
  ),
  EpubFailure.noText => context.tr(
    '这本书没有可读的文字章节。',
    'This book has no readable text chapters.',
  ),
  EpubFailure.invalid || EpubFailure.unsupported => context.tr(
    '无法识别这本书，请选择完整的 UTF-8 文字版 EPUB。',
    'Choose an intact text EPUB with UTF-8 chapters.',
  ),
  _ => context.tr(
    '暂时无法读取文件，请重新选择。',
    'Could not read the file. Choose it again.',
  ),
};
