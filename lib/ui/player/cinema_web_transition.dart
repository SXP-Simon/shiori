import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:shiori/services/player/cinema_host.dart';

/// Web playback needs the theater route and cannot replace a floating video.
class CinemaWebTransition {
  CinemaWebTransition(this.window) {
    window.addListener(_continue);
  }

  final ValueListenable<CinemaMode> window;
  ModalRoute<Object?>? _fullscreenRoute;
  bool _fullscreen = false;
  Completer<bool>? _waiting;

  bool get waiting => _waiting != null;
  bool get _inPictureInPicture =>
      window.value == CinemaMode.entering ||
      window.value == CinemaMode.floating;

  Future<bool> waitUntilInline() {
    if (!_fullscreen && !_inPictureInPicture) return SynchronousFuture(true);
    final request = _waiting ??= Completer<bool>();
    _continue();
    return request.future;
  }

  void fullscreenEntered() => _fullscreen = true;

  void trackFullscreenRoute(ModalRoute<Object?>? route) {
    _fullscreenRoute = route;
    if (waiting && route?.isCurrent == true) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _continue());
    }
  }

  void fullscreenExited() {
    _fullscreen = false;
    _fullscreenRoute = null;
    _continue();
  }

  void _continue() {
    final request = _waiting;
    if (request == null || _inPictureInPicture) return;
    if (_fullscreen) {
      final route = _fullscreenRoute;
      // A caption menu or capture dialog can be above the full-screen player.
      // Only pop the video route itself once it is current again.
      if (route != null && route.isCurrent) route.navigator?.pop();
      return;
    }
    _waiting = null;
    request.complete(true);
  }

  void cancel() {
    final request = _waiting;
    _waiting = null;
    request?.complete(false);
  }

  void dispose() {
    window.removeListener(_continue);
    cancel();
  }
}
