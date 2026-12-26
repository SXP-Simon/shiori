import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:path_provider/path_provider.dart';

const _channel = MethodChannel('io.shiori.nouveau.shiori/cinema');

enum CinemaMode { unavailable, inline, entering, floating }

/// The activity owns a single system window. Only its current video may
/// receive controls, even if another theater is below it in the route stack.
class CinemaWindow extends ValueNotifier<CinemaMode> {
  CinemaWindow() : super(CinemaMode.unavailable);

  static CinemaWindow? _owner;
  bool _disposed = false;

  Future<void> initialize() async {
    if (!Platform.isAndroid) return;
    try {
      final supported = await _channel.invokeMethod<bool>('supported');
      if (!_disposed && supported == true) value = CinemaMode.inline;
    } on PlatformException {
      // An OEM may disable picture-in-picture.
    } on MissingPluginException {
      // Leave native-only controls hidden.
    }
  }

  Future<bool> enter({
    required double aspect,
    required bool playing,
    required bool chinese,
    required void Function(String) control,
    ({Rect rect, Size viewSize})? source,
  }) async {
    if (_disposed || value != CinemaMode.inline || _owner != null) return false;
    _owner = this;
    _channel.setMethodCallHandler((call) async {
      if (_disposed || _owner != this) return;
      if (call.method == 'mode') {
        if (call.arguments == true) {
          value = CinemaMode.floating;
        } else {
          _release();
          value = CinemaMode.inline;
        }
      } else if (call.method == 'control' && value == CinemaMode.floating) {
        control(call.arguments as String);
      }
    });
    value = CinemaMode.entering;
    try {
      final entered = await _channel.invokeMethod<bool>('enter', {
        'aspect': aspect,
        'playing': playing,
        'chinese': chinese,
        if (source != null) ...{
          'sourceRect': <int>[
            source.rect.left.toInt(),
            source.rect.top.toInt(),
            source.rect.right.toInt(),
            source.rect.bottom.toInt(),
          ],
          'viewSize': <int>[
            source.viewSize.width.round(),
            source.viewSize.height.round(),
          ],
        },
      });
      if (entered == true) return true;
    } on PlatformException {
      // The user can revoke PiP permission after the capability check.
    } on MissingPluginException {
      // The activity may have detached while the window was entering.
    }
    _release();
    if (!_disposed) value = CinemaMode.inline;
    return false;
  }

  Future<void> syncPlaying(bool playing) async {
    if (_disposed || _owner != this || value != CinemaMode.floating) return;
    try {
      await _channel.invokeMethod<void>('playing', playing);
    } on PlatformException {
      // Closing the window can race the last playback event.
    }
  }

  void _release() {
    if (_owner != this) return;
    _owner = null;
    _channel.setMethodCallHandler(null);
  }

  @override
  void dispose() {
    _disposed = true;
    _release();
    super.dispose();
  }
}

Future<Directory> captureDirectory() async {
  if (Platform.isAndroid) {
    final path = await _channel.invokeMethod<String>('directory');
    if (path == null) throw const FileSystemException();
    return Directory(path);
  }
  final temp = await getTemporaryDirectory();
  return Directory('${temp.path}/cinema');
}

/// Android 10+ writes a pending MediaStore entry. Older Android versions
/// and iOS present a document picker. Desktop platforms use Downloads/Shiori.
Future<bool> saveFrame(File file) async {
  if (Platform.isAndroid || Platform.isIOS) {
    return await _channel.invokeMethod<bool>('save', {'path': file.path}) ??
        false;
  }
  var parent = await getDownloadsDirectory();
  // path_provider_linux calls xdg-user-dir, absent on minimal desktops.
  if (parent == null && Platform.isLinux) {
    final home = Platform.environment['HOME'];
    if (home != null && home.startsWith('/') && home != '/') {
      parent = Directory('$home/Downloads');
    }
  }
  if (parent == null) throw const FileSystemException();
  final folder = await Directory(
    '${parent.path}/Shiori',
  ).create(recursive: true);
  final destination = File('${folder.path}/${file.uri.pathSegments.last}');
  await destination.create(exclusive: true);
  try {
    await file.copy(destination.path);
  } catch (_) {
    if (await destination.exists()) await destination.delete();
    rethrow;
  }
  return true;
}

/// The plugin requires a specific accelerated OpenGL pixel format on macOS.
/// Swift probes the same format before a controller can try to use it.
Future<VideoControllerConfiguration> macOSVideoConfiguration() async {
  try {
    if (await _channel.invokeMethod<bool>('supportsAcceleratedVideo') == true) {
      return const VideoControllerConfiguration();
    }
  } on PlatformException {
    // A failed probe must not bring down the player.
  } on MissingPluginException {
    // A custom host may not implement the probe.
  }
  return const VideoControllerConfiguration(
    enableHardwareAcceleration: false,
    hwdec: 'no',
  );
}
