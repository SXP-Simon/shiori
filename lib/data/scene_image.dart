import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:file_selector_platform_interface/file_selector_platform_interface.dart';
import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform;
import 'package:flutter/services.dart' show MethodChannel, PlatformException;
import 'package:shiori/data/scene_search.dart' show sceneImageType;

enum SceneImageIssue { invalid, tooLarge, pickerFailed }

class SceneImageException implements Exception {
  const SceneImageException(this.issue);

  final SceneImageIssue issue;
}

const _inputLimit = 12 * 1024 * 1024;
const _tooLarge = SceneImageException(SceneImageIssue.tooLarge);
const _invalid = SceneImageException(SceneImageIssue.invalid);

abstract final class SceneImagePicker {
  static const _android = MethodChannel('io.shiori.nouveau.shiori/scene_image');
  static const _types = XTypeGroup(
    label: 'JPEG, PNG, WebP',
    extensions: ['jpg', 'jpeg', 'png', 'webp'],
    mimeTypes: ['image/jpeg', 'image/png', 'image/webp'],
    uniformTypeIdentifiers: [
      'public.jpeg',
      'public.png',
      'org.webmproject.webp',
    ],
  );
  static bool _picking = false;

  /// Returns a metadata-free PNG, or null when the dialog is dismissed.
  static Future<Uint8List?> pick() async {
    if (_picking) return null;
    _picking = true;
    try {
      final bytes = defaultTargetPlatform == TargetPlatform.android
          ? await _android.invokeMethod<Uint8List>('pick')
          : await _openFile();
      if (bytes == null) return null;
      return await prepareSceneImage(bytes);
    } on SceneImageException {
      rethrow;
    } on PlatformException catch (error) {
      if (error.code == 'too_large') throw _tooLarge;
      throw const SceneImageException(SceneImageIssue.pickerFailed);
    } catch (_) {
      // Do not expose document paths, names or provider messages.
      throw const SceneImageException(SceneImageIssue.pickerFailed);
    } finally {
      _picking = false;
    }
  }

  static Future<Uint8List?> _openFile() async {
    final file = await FileSelectorPlatform.instance.openFile(
      acceptedTypeGroups: const [_types],
    );
    if (file == null) return null;
    if (await file.length() > _inputLimit) throw _tooLarge;
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in file.openRead()) {
      // A selected file may change between stat and read.
      if (bytes.length + chunk.length > _inputLimit) throw _tooLarge;
      bytes.add(chunk);
    }
    return bytes.takeBytes();
  }
}

/// Validate before decoding and always encode fresh pixels, including for a
/// small PNG. Never forward the original file's EXIF, text or trailing data.
Future<Uint8List> prepareSceneImage(Uint8List bytes) async {
  if (bytes.length > _inputLimit) throw _tooLarge;
  if (sceneImageType(bytes) == null) throw _invalid;
  ui.ImmutableBuffer? buffer;
  ui.ImageDescriptor? descriptor;
  ui.Codec? codec;
  ui.Image? image;
  try {
    buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    descriptor = await ui.ImageDescriptor.encoded(buffer);
    final w = descriptor.width;
    final h = descriptor.height;
    if (w <= 0 || h <= 0) throw _invalid;
    if (w > 8192 || h > 8192 || w * h > 16 * 1024 * 1024) throw _tooLarge;

    // Leave room under the service limit even for incompressible RGBA data.
    final scale = math.min(
      1.0,
      math.min(960 / math.max(w, h), math.sqrt(700000 / (w * h))),
    );
    codec = await descriptor.instantiateCodec(
      targetWidth: math.max(1, (w * scale).round()),
      targetHeight: math.max(1, (h * scale).round()),
    );
    if (codec.frameCount != 1) throw _invalid;
    image = (await codec.getNextFrame()).image;
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    if (png == null || png.lengthInBytes == 0) throw _invalid;
    if (png.lengthInBytes > 3000000) throw _tooLarge;
    return Uint8List.sublistView(png);
  } on SceneImageException {
    rethrow;
  } catch (_) {
    throw _invalid;
  } finally {
    image?.dispose();
    codec?.dispose();
    descriptor?.dispose();
    buffer?.dispose();
  }
}
