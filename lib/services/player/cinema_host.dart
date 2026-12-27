import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart' show Player;
import 'package:media_kit_video/media_kit_video.dart';
import 'package:path_provider/path_provider.dart';

const _channel = MethodChannel('io.shiori.nouveau.shiori/cinema');

enum CinemaMode { unavailable, inline, entering, floating }

enum CinemaGestureKind { brightness, volume }

/// Coordinates smooth, clamped vertical swipe brightness and volume controls.
/// Uses native window brightness / Android media stream when available, with
/// a visual dimmer scrim and player volume fallback on desktop platforms.
class CinemaDeviceControls extends ChangeNotifier {
  CinemaDeviceControls({this.usePlatformChannel = true});

  static const double maxGestureStep = 0.045;
  final bool usePlatformChannel;

  double _brightness = 0.75;
  double _volume = 1.0;
  bool _nativeBrightness = false;
  bool _nativeVolume = false;
  bool _disposed = false;
  bool _initialized = false;
  CinemaGestureKind? _activeKind;
  Timer? _hudTimer;
  Timer? _channelDebounce;
  double? _pendingBrightness;
  double? _pendingVolume;

  double get brightness => _brightness;
  double get volume => _volume;
  bool get nativeBrightness => _nativeBrightness;
  bool get nativeVolume => _nativeVolume;
  CinemaGestureKind? get activeKind => _activeKind;
  double get activeValue => switch (_activeKind) {
    CinemaGestureKind.brightness => _brightness,
    CinemaGestureKind.volume => _volume,
    null => 0.0,
  };

  /// Fallback screen dimmer opacity when native window brightness is unavailable.
  double get visualDimOpacity =>
      _nativeBrightness ? 0.0 : ((1.0 - _brightness) * 0.72).clamp(0.0, 0.72);

  Future<void> initialize(Player player) async {
    if (_initialized || _disposed) return;
    _initialized = true;
    _volume = (player.state.volume / 100.0).clamp(0.0, 1.0);
    if (!usePlatformChannel || (!Platform.isAndroid && !Platform.isIOS)) return;
    try {
      final b = await _channel.invokeMethod<num>('getBrightness');
      if (!_disposed && b != null && b.isFinite) {
        _nativeBrightness = true;
        _brightness = b.toDouble().clamp(0.01, 1.0);
      }
    } on PlatformException {
      // Fall back to visual dimmer scrim.
    } on MissingPluginException {
      // Fall back to visual dimmer scrim.
    }
    if (Platform.isAndroid) {
      try {
        final v = await _channel.invokeMethod<num>('getVolume');
        if (!_disposed && v != null && v.isFinite) {
          _nativeVolume = true;
          _volume = v.toDouble().clamp(0.0, 1.0);
        }
      } on PlatformException {
        // Fall back to mpv player volume.
      } on MissingPluginException {
        // Fall back to mpv player volume.
      }
    }
    if (!_disposed) notifyListeners();
  }

  void _showHud(CinemaGestureKind kind) {
    _activeKind = kind;
    _hudTimer?.cancel();
    _hudTimer = Timer(const Duration(milliseconds: 700), () {
      if (_disposed) return;
      _activeKind = null;
      notifyListeners();
    });
    notifyListeners();
  }

  void applyBrightnessTarget(double rawTarget) {
    if (_disposed || !rawTarget.isFinite) return;
    final clampedTarget = rawTarget.clamp(0.01, 1.0);
    final step = (clampedTarget - _brightness).clamp(
      -maxGestureStep,
      maxGestureStep,
    );
    final next = (_brightness + step).clamp(0.01, 1.0);
    _brightness = next;
    _showHud(CinemaGestureKind.brightness);
    if (!_nativeBrightness) return;
    _pendingBrightness = next;
    _channelDebounce ??= Timer(const Duration(milliseconds: 16), () {
      _flushPlatform();
    });
  }

  void applyVolumeTarget(double rawTarget, Player player) {
    if (_disposed || !rawTarget.isFinite) return;
    final clampedTarget = rawTarget.clamp(0.0, 1.0);
    final step = (clampedTarget - _volume).clamp(
      -maxGestureStep,
      maxGestureStep,
    );
    final next = (_volume + step).clamp(0.0, 1.0);
    _volume = next;
    _showHud(CinemaGestureKind.volume);
    if (!_nativeVolume) {
      unawaited(player.setVolume(next * 100.0).catchError((_) {}));
      return;
    }
    _pendingVolume = next;
    unawaited(_applyNativeVolume(next, player));
  }

  Future<void> _applyNativeVolume(double level, Player player) async {
    try {
      final gain = await _channel.invokeMethod<num>('setVolume', level);
      if (_disposed || gain == null || !gain.isFinite) return;
      // Only apply the latest target gain to avoid jitter from racing calls.
      if (_pendingVolume == level) {
        await player.setVolume(gain.toDouble().clamp(0.0, 100.0));
      }
    } on PlatformException {
      // Fall back to direct player volume if native audio call fails.
      if (!_disposed) {
        unawaited(player.setVolume(level * 100.0).catchError((_) {}));
      }
    } on MissingPluginException {
      if (!_disposed) {
        unawaited(player.setVolume(level * 100.0).catchError((_) {}));
      }
    }
  }

  void _flushPlatform() {
    _channelDebounce?.cancel();
    _channelDebounce = null;
    final b = _pendingBrightness;
    _pendingBrightness = null;
    if (b != null && _nativeBrightness) {
      unawaited(
        _channel.invokeMethod<void>('setBrightness', b).catchError((_) {}),
      );
    }
  }

  void reset({Player? player}) {
    if (_nativeBrightness) {
      unawaited(
        _channel.invokeMethod<void>('resetBrightness').catchError((_) {}),
      );
    }
    if (_nativeVolume && player != null) {
      unawaited(player.setVolume(100.0).catchError((_) {}));
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _hudTimer?.cancel();
    _channelDebounce?.cancel();
    if (_nativeBrightness) {
      unawaited(
        _channel.invokeMethod<void>('resetBrightness').catchError((_) {}),
      );
    }
    super.dispose();
  }
}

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
