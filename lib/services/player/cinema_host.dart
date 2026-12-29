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
/// a visual dimmer and player gain when the device can't change those levels.
class CinemaDeviceControls extends ChangeNotifier {
  CinemaDeviceControls({this.usePlatformChannel = true});

  static const double maxGestureStep = 0.045;
  // All player routes share one native screen. Only the last writer may
  // restore it when its route closes or switches to web playback.
  static CinemaDeviceControls? _brightnessOwner;

  final bool usePlatformChannel;

  double _brightness = 1.0;
  double _volume = 1.0;
  bool _nativeBrightness = false;
  bool _nativeVolume = false;
  bool _disposed = false;
  int _gesture = 0;
  int _volumeRequest = 0;
  double? _systemVolume;
  CinemaGestureKind? _dragKind;
  double? _waitingDelta;
  CinemaGestureKind? _activeKind;
  Timer? _hudTimer;
  Timer? _channelDebounce;
  double? _pendingBrightness;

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

  // media_kit keeps the first absolute levels for the lifetime of each HUD.
  // Re-read the level at the start of a drag so another HUD, hardware keys,
  // and the OS can change it without reversing the user's next gesture.
  void beginGesture(CinemaGestureKind kind, Player player) {
    if (_disposed) return;
    _dragKind = kind;
    final id = ++_gesture;
    _waitingDelta = null;
    final brightness = kind == CinemaGestureKind.brightness;
    final native =
        usePlatformChannel &&
        (defaultTargetPlatform == TargetPlatform.android ||
            (brightness && defaultTargetPlatform == TargetPlatform.iOS));
    if (native) {
      if (brightness) _flushPlatform();
      _waitingDelta = 0;
      unawaited(_readLevel(id, brightness, player));
    } else if (!brightness) {
      _volume = (player.state.volume / 100.0).clamp(0.0, 1.0);
    }
  }

  Future<void> _readLevel(int id, bool brightness, Player player) async {
    num? current;
    try {
      current = await _channel.invokeMethod<num>(
        brightness ? 'getBrightness' : 'getVolume',
      );
    } on PlatformException {
      // Use the local player or visual dimmer when the device rejects access.
    } on MissingPluginException {
      // The activity may have detached.
    }
    if (_disposed || id != _gesture) return;
    final level = current != null && current.isFinite
        ? current.toDouble().clamp(0.0, 1.0)
        : null;
    if (brightness) {
      if (level != null) {
        _brightness = level.clamp(0.01, 1.0);
      } else if (_nativeBrightness) {
        _brightness = 1.0;
      }
      _nativeBrightness = level != null;
    } else {
      _nativeVolume = level != null;
      if (level == null) {
        _volume = (player.state.volume / 100.0).clamp(0.0, 1.0);
      } else if (level != _systemVolume) {
        // Preserve our finer software gain only while the hardware step matches.
        _volume = level;
      }
      _systemVolume = level;
    }
    final delta = _waitingDelta;
    _waitingDelta = null;
    if (delta != null && delta != 0) updateGesture(delta, player);
  }

  void updateGesture(double delta, Player player) {
    if (_disposed || !delta.isFinite || _dragKind == null) return;
    if (_waitingDelta != null) {
      // A slow platform read must not replay a queue of stale swipes.
      _waitingDelta = (_waitingDelta! + delta).clamp(
        -maxGestureStep,
        maxGestureStep,
      );
    } else if (_dragKind == CinemaGestureKind.brightness) {
      applyBrightnessTarget(_brightness + delta);
    } else {
      applyVolumeTarget(_volume + delta, player);
    }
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
    final changed = next != _brightness;
    _brightness = next;
    _showHud(CinemaGestureKind.brightness);
    if (!changed || !_nativeBrightness) return;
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
    if (step == 0) return;
    if (!_nativeVolume) {
      unawaited(player.setVolume(next * 100.0).catchError((_) {}));
      return;
    }
    unawaited(_applyNativeVolume(next, step, player, ++_volumeRequest));
  }

  Future<void> _applyNativeVolume(
    double level,
    double step,
    Player player,
    int request,
  ) async {
    List<num>? result;
    try {
      result = await _channel.invokeListMethod<num>('setVolume', level);
    } on PlatformException {
      // Fall back to direct player volume on fixed or restricted devices.
    } on MissingPluginException {
      // The activity may have detached.
    }
    if (_disposed || request != _volumeRequest) return;
    double gain;
    if (result != null &&
        result.length == 2 &&
        result.every((n) => n.isFinite)) {
      _systemVolume = result.first.toDouble();
      gain = result.last.toDouble().clamp(0.0, 100.0);
    } else {
      _nativeVolume = false;
      _systemVolume = null;
      // The system and player gains are multiplicative. On a denied write,
      // applying the absolute system target again would double-attenuate.
      _volume = (player.state.volume / 100.0 + step).clamp(0.0, 1.0);
      gain = _volume * 100.0;
      notifyListeners();
    }
    await player.setVolume(gain).catchError((_) {});
  }

  void _flushPlatform() {
    _channelDebounce?.cancel();
    _channelDebounce = null;
    final b = _pendingBrightness;
    _pendingBrightness = null;
    if (b != null && _nativeBrightness) {
      _brightnessOwner = this;
      unawaited(
        _channel.invokeMethod<void>('setBrightness', b).catchError((_) {}),
      );
    }
  }

  void reset() {
    _gesture++;
    _volumeRequest++;
    _dragKind = null;
    _waitingDelta = null;
    _hudTimer?.cancel();
    _channelDebounce?.cancel();
    _channelDebounce = null;
    _pendingBrightness = null;
    _nativeBrightness = false;
    _brightness = 1.0;
    if (_brightnessOwner == this) {
      _brightnessOwner = null;
      unawaited(
        _channel.invokeMethod<void>('resetBrightness').catchError((_) {}),
      );
    }
    _activeKind = null;
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    reset();
    super.dispose();
  }
}

typedef _WindowState = ({
  bool playing,
  bool autoEnter,
  bool chinese,
  double? aspect,
  ({Rect rect, Size viewSize})? source,
});

/// The activity owns a single system window. Only its current video may
/// receive controls, even if another theater is below it in the route stack.
class CinemaWindow extends ValueNotifier<CinemaMode> {
  CinemaWindow({required this.control, required this.onInterrupt})
    : super(CinemaMode.unavailable);

  final ValueChanged<String> control;
  final VoidCallback onInterrupt;
  static CinemaWindow? _owner;
  bool _disposed = false;
  bool _connected = false;
  _WindowState? _last;

  Future<void> initialize() async {
    if (defaultTargetPlatform != TargetPlatform.android &&
        defaultTargetPlatform != TargetPlatform.iOS) {
      return;
    }
    try {
      final supported = await _channel.invokeMethod<bool>('supported');
      if (_disposed) return;
      // Audio interruptions still apply on phones without PiP.
      _connected = supported != null;
      if (supported == true) value = CinemaMode.inline;
    } on PlatformException {
      // An OEM may disable picture-in-picture.
    } on MissingPluginException {
      // Leave native-only controls hidden.
    }
  }

  void _claim() {
    if (_owner == this) return;
    _owner?._last = null;
    _owner = this;
    _channel.setMethodCallHandler((call) async {
      if (_disposed || _owner != this) return;
      switch (call.method) {
        case 'mode':
          value = call.arguments == true
              ? CinemaMode.floating
              : CinemaMode.inline;
        case 'control':
          if (value == CinemaMode.floating) control(call.arguments as String);
        case 'interrupt':
          if (_last?.playing == true) onInterrupt();
      }
    });
  }

  /// Prepare Android's Home gesture before the activity loses focus.
  /// Never let an idle theater disarm a newer player's session.
  void sync({
    required bool playing,
    required bool autoEnter,
    required bool chinese,
    double? aspect,
    ({Rect rect, Size viewSize})? source,
  }) {
    if (!_connected || _disposed || (!playing && _owner != this)) return;
    // On iOS and Android devices without PiP the host manages audio only.
    // A late aspect or locale change must not reactivate an interrupted
    // session while the player is still processing the pause.
    if (value == CinemaMode.unavailable && _last?.playing == playing) return;
    final enabled =
        playing && autoEnter && aspect != null && value == CinemaMode.inline;
    final state = (
      playing: playing,
      autoEnter: enabled,
      chinese: chinese,
      aspect: aspect,
      source: enabled ? source : null,
    );
    if (_last == state) return;
    _claim();
    _last = state;
    unawaited(_send('playback', state));
  }

  Future<bool> _send(String method, _WindowState state) async {
    final source = state.source;
    try {
      return await _channel.invokeMethod<bool>(method, {
            'playing': state.playing,
            'chinese': state.chinese,
            'autoEnter': state.autoEnter,
            'aspect': state.aspect,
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
          }) ==
          true;
    } on PlatformException {
      // The user can revoke PiP permission after the capability check.
    } on MissingPluginException {
      // The activity may have detached.
    }
    return false;
  }

  Future<bool> enter({
    required double aspect,
    required bool playing,
    required bool chinese,
    ({Rect rect, Size viewSize})? source,
  }) async {
    if (_disposed || value != CinemaMode.inline) return false;
    _claim();
    value = CinemaMode.entering;
    final state = (
      playing: playing,
      autoEnter: false,
      chinese: chinese,
      aspect: aspect,
      source: source,
    );
    _last = state;
    final entered = await _send('enter', state);
    if (!entered && !_disposed && value == CinemaMode.entering) {
      value = CinemaMode.inline;
    }
    return entered;
  }

  @override
  void dispose() {
    if (_owner == this) {
      sync(playing: false, autoEnter: false, chinese: false);
      _owner = null;
      _channel.setMethodCallHandler(null);
    }
    _disposed = true;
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
