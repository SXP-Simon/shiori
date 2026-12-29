import 'dart:typed_data';

import 'package:file_selector_platform_interface/file_selector_platform_interface.dart';
import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform;
import 'package:flutter/services.dart' show MethodChannel, PlatformException;
import 'package:shiori/data/selected_document.dart';

enum LocalBookFormat {
  epub(
    16 << 20,
    XTypeGroup(
      label: 'EPUB',
      extensions: ['epub'],
      mimeTypes: ['application/epub+zip'],
      uniformTypeIdentifiers: ['org.idpf.epub-container'],
    ),
  ),
  cbz(
    32 << 20,
    XTypeGroup(
      label: 'CBZ, ZIP',
      extensions: ['cbz', 'zip'],
      mimeTypes: [
        'application/vnd.comicbook+zip',
        'application/x-cbz',
        'application/zip',
      ],
      uniformTypeIdentifiers: ['public.zip-archive'],
    ),
  );

  const LocalBookFormat(this.maxBytes, this._type);

  final int maxBytes;
  final XTypeGroup _type;

  XTypeGroup get type {
    // iOS ignores extension filters and has no built-in type for .cbz.
    // Let document providers with an unknown type offer a file as data.
    if (this == cbz && defaultTargetPlatform == TargetPlatform.iOS) {
      return const XTypeGroup(
        label: 'CBZ, ZIP',
        uniformTypeIdentifiers: ['public.data'],
      );
    }
    return _type;
  }
}

enum LocalBookPickFailure implements Exception { tooLarge, unavailable }

abstract final class LocalBookPicker {
  static const _android = MethodChannel('io.shiori.nouveau.shiori/local_book');
  static bool _picking = false;

  /// Pick one file. The extension filter is a hint, not a format check.
  /// The corresponding book parser must verify the contents before display.
  static Future<Uint8List?> pick(LocalBookFormat format) async {
    if (_picking) return null;
    _picking = true;
    try {
      final bytes = defaultTargetPlatform == TargetPlatform.android
          ? await _android.invokeMethod<Uint8List>(format.name)
          : await selectDocument(format.type, limit: format.maxBytes);
      if (bytes != null && bytes.length > format.maxBytes) {
        throw const DocumentTooLarge();
      }
      return bytes;
    } on DocumentTooLarge {
      throw LocalBookPickFailure.tooLarge;
    } on PlatformException catch (error) {
      if (error.code == 'too_large') throw LocalBookPickFailure.tooLarge;
      throw LocalBookPickFailure.unavailable;
    } catch (_) {
      // Provider names, paths and exception messages are private.
      throw LocalBookPickFailure.unavailable;
    } finally {
      _picking = false;
    }
  }
}
