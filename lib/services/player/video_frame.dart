import 'dart:io';
import 'dart:ui' as ui;

import 'package:media_kit/media_kit.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'cinema_host.dart';
import 'raw_frame.dart';

String visibleCue(Iterable<String> lines) => lines
    .map((line) => line.trim())
    .where((line) => line.isNotEmpty)
    .join('\n');

// libmpv logs these command failures through the same stream as decoder and
// network errors. They describe a failed capture, not an unusable video.
bool isFrameCaptureError(String message) => switch (message) {
  'Error writing screenshot!' ||
  'Taking screenshot failed.' ||
  'Error when converting image.' => true,
  _ => false,
};

/// Owns the original PNG and one decoded image for the lifetime of the preview.
/// The same painter draws the preview and the optional captioned file.
class VideoFrame {
  VideoFrame._(
    this.original,
    this.image,
    this.cue,
    this.style,
    this.locale,
    this.direction,
  );

  final File original;
  final ui.Image image;
  final String cue;
  final NouveauCaptionStyle style;
  final ui.Locale locale;
  final ui.TextDirection direction;
  File? _captioned;

  ui.Size get size => ui.Size(image.width.toDouble(), image.height.toDouble());

  static Future<VideoFrame> capture({
    required Player player,
    required String cue,
    required NouveauCaptionStyle style,
    required ui.Locale locale,
    required ui.TextDirection direction,
  }) async {
    final backend = player.platform;
    if (backend is! NativePlayer) throw UnsupportedError('No native video');
    return prepare(
      root: await captureDirectory(),
      cue: cue,
      style: style,
      locale: locale,
      direction: direction,
      write: (path) async {
        if (Platform.isIOS || Platform.isMacOS || Platform.isWindows) {
          return writeRawFrame(backend, path);
        }
        // SDR PNGs should use the same sRGB space as Flutter's caption layer.
        // Preserve mpv's native tags for wide-gamut and HDR originals.
        final params = player.state.videoParams;
        final sdr =
            const {
              null,
              'bt.709',
              'bt.601-625',
              'bt.601-525',
            }.contains(params.primaries) &&
            const {null, 'bt.1886', 'srgb', 'bt.709'}.contains(params.gamma);
        await backend.setProperty(
          'screenshot-tag-colorspace',
          sdr ? 'no' : 'yes',
        );
        // The native encoder avoids a full Dart copy. 'video' excludes OSD
        // and libass so neither the controls nor duplicate text can get in.
        await backend.command(['screenshot-to-file', path, 'video']);
        if (Platform.isLinux && !await File(path).exists()) {
          await writeRawFrame(backend, path);
        }
      },
    );
  }

  static Future<VideoFrame> prepare({
    required Directory root,
    required String cue,
    required NouveauCaptionStyle style,
    required ui.Locale locale,
    required ui.TextDirection direction,
    required Future<void> Function(String) write,
  }) async {
    await root.create(recursive: true);
    // Also reclaim abandoned previews after an unexpected process exit.
    final expiration = DateTime.now().subtract(const Duration(days: 1));
    await for (final entry in root.list(followLinks: false)) {
      if (entry is! Directory ||
          !entry.path.startsWith(
            '${root.path}${Platform.pathSeparator}frame-',
          )) {
        continue;
      }
      try {
        if ((await entry.stat()).modified.isBefore(expiration)) {
          await entry.delete(recursive: true);
        }
      } on FileSystemException {
        // A stale preview should not prevent the next capture.
      }
    }
    final folder = await root.createTemp('frame-');
    final time = DateTime.now().toIso8601String().replaceAll(
      RegExp('[^0-9]'),
      '',
    );
    final file = File('${folder.path}/Shiori-$time.png');
    try {
      await write(file.path);
      return await _decode(file, cue, style, locale, direction);
    } catch (_) {
      await _clean(folder);
      rethrow;
    }
  }

  static Future<VideoFrame> _decode(
    File file,
    String cue,
    NouveauCaptionStyle style,
    ui.Locale locale,
    ui.TextDirection direction,
  ) async {
    final buffer = await ui.ImmutableBuffer.fromFilePath(file.path);
    final codec = await ui.instantiateImageCodecFromBuffer(buffer);
    try {
      final decoded = await codec.getNextFrame();
      return VideoFrame._(file, decoded.image, cue, style, locale, direction);
    } finally {
      codec.dispose();
    }
  }

  NouveauCinemaFramePainter painter({required bool captions}) =>
      NouveauCinemaFramePainter(
        image: image,
        cue: captions ? cue : '',
        style: style,
        direction: direction,
        locale: locale,
      );

  Future<File> export({required bool captions}) async {
    if (!captions || cue.trim().isEmpty) return original;
    if (_captioned != null) return _captioned!;
    final file = File(
      '${original.path.substring(0, original.path.length - 4)}-cc.png',
    );
    final recorder = ui.PictureRecorder();
    painter(captions: true).render(ui.Canvas(recorder));
    final picture = recorder.endRecording();
    try {
      final output = await picture.toImage(image.width, image.height);
      try {
        final data = await output.toByteData(format: ui.ImageByteFormat.png);
        if (data == null) throw StateError('PNG encoding failed');
        await file.writeAsBytes(
          data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
        );
      } finally {
        output.dispose();
      }
    } finally {
      picture.dispose();
    }
    return _captioned = file;
  }

  Future<void> dispose() async {
    image.dispose();
    await _clean(original.parent);
  }

  static Future<void> _clean(Directory folder) async {
    try {
      await folder.delete(recursive: true);
    } on FileSystemException {
      // The OS may already have reclaimed the cache directory.
    }
  }
}
