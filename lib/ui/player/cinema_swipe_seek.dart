import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:media_kit/media_kit.dart' show Player;
import 'package:shiori_ui/shiori_ui.dart';

/// Use displacement from touch-down, never a sum of rounded frame deltas.
/// The first few pixels absorb finger jitter. A short adjustment has 40% of
/// the average sensitivity, then the curve gradually approaches 90 s/screen.
Duration cinemaSwipeOffset({
  required double dx,
  required double width,
  required Duration duration,
}) {
  if (duration <= Duration.zero || !dx.isFinite || !width.isFinite) {
    return Duration.zero;
  }
  const slack = 12.0;
  final span = math.max(320.0, width) - slack;
  final x = ((dx.abs() - slack) / span).clamp(0.0, 1.0);
  final ms = math.min(duration.inMilliseconds, 90000);
  final tenths = (ms * x * (.4 + .6 * x) / 100).round();
  return Duration(milliseconds: (dx < 0 ? -100 : 100) * tenths);
}

typedef CinemaSeekPreview = ({
  Duration origin,
  Duration position,
  Duration duration,
  bool cancelling,
  bool committed,
});

/// Owned by the theater so a media change can invalidate a touch even before
/// Flutter accepts the horizontal drag. The player is reused across episodes.
class CinemaSwipeSeek extends ValueNotifier<CinemaSeekPreview?> {
  CinemaSwipeSeek({
    required this.player,
    required this.seekTo,
    required this.available,
  }) : super(null) {
    addListener(() => visible.value = value != null);
  }

  // Bars and captions only need to react at entry and exit, never per pixel.
  final visible = ValueNotifier(false);

  final Player player;
  final ValueChanged<Duration> seekTo;
  final bool Function() available;
  Timer? _hide;
  Timer? _tapTimeout;
  ({Offset point, int side, Duration? target})? _lastTap;
  bool _button = false;
  ({Offset point, Size size, Duration origin, Duration duration})? _drag;

  void _down(Offset point, Size size) {
    final busy = _drag != null;
    _hide?.cancel();
    value = null;
    _button = false;
    if (busy || !available()) {
      cancel();
      return;
    }
    final state = player.state;
    if (state.duration <= Duration.zero) return;
    final origin = state.position.isNegative
        ? Duration.zero
        : state.position > state.duration
        ? state.duration
        : state.position;
    _drag = (
      point: point,
      size: size,
      origin: origin,
      duration: state.duration,
    );
  }

  // The stock controls schedule a relative seek 400 ms after a
  // double tap. Resolve taps immediately instead, through the same bounded
  // absolute seek as dragging. A following swipe or new episode always wins.
  void buttonDown() {
    _button = true;
    _lastTap = null;
  }

  void _up(Offset point) {
    final drag = _drag;
    if (drag == null || value != null || _button || !available()) return;
    if ((point - drag.point).distance > kTouchSlop) return;
    final fraction = (point.dx + 16) / drag.size.width;
    final side = fraction < 1 / 3
        ? -1
        : fraction > 2 / 3
        ? 1
        : 0;
    final previous = _lastTap;
    _lastTap = null;
    if (side == 0) return;
    final repeated =
        previous != null &&
        previous.side == side &&
        (previous.point - point).distance <= kDoubleTapSlop;
    final origin = previous?.target ?? drag.origin;
    final target = repeated
        ? _bound(origin, Duration(seconds: 10 * side), drag.duration)
        : null;
    _lastTap = (point: point, side: side, target: target);
    _tapTimeout?.cancel();
    _tapTimeout = Timer(kDoubleTapTimeout, () => _lastTap = null);
    if (target != null && target != origin) {
      _commit(origin, target, drag.duration);
    }
  }

  Duration _bound(Duration origin, Duration offset, Duration duration) {
    // A paused seek to EOF can trigger auto-next. Stay on the last frame.
    var end = duration;
    if (!player.state.playing && offset > Duration.zero) {
      final lastFrame = end - const Duration(milliseconds: 100);
      end = lastFrame < origin ? origin : lastFrame;
    }
    final target = origin + offset;
    return target.isNegative
        ? Duration.zero
        : target > end
        ? end
        : target;
  }

  void _move(Offset point) {
    final drag = _drag;
    if (drag == null) return;
    final delta = point - drag.point;
    final offset = cinemaSwipeOffset(
      dx: delta.dx,
      width: drag.size.width,
      duration: drag.duration,
    );
    _lastTap = null;
    value = (
      origin: drag.origin,
      position: _bound(drag.origin, offset, drag.duration),
      duration: drag.duration,
      cancelling: -delta.dy >= (drag.size.height * .28).clamp(48.0, 112.0),
      committed: false,
    );
  }

  void _end() {
    final preview = value;
    if (_drag == null ||
        preview == null ||
        preview.cancelling ||
        preview.position == preview.origin ||
        !available()) {
      cancel();
      return;
    }
    _commit(preview.origin, preview.position, preview.duration);
  }

  void _commit(Duration origin, Duration target, Duration duration) {
    _drag = null;
    value = (
      origin: origin,
      position: target,
      duration: duration,
      cancelling: false,
      committed: true,
    );
    _hide = Timer(const Duration(milliseconds: 550), cancel);
    seekTo(target);
  }

  void cancel() {
    _drag = null;
    _tapTimeout?.cancel();
    _lastTap = null;
    _hide?.cancel();
    _hide = null;
    value = null;
  }

  @override
  void dispose() {
    _tapTimeout?.cancel();
    _hide?.cancel();
    visible.dispose();
    super.dispose();
  }
}

/// Leave single taps, the timeline and existing volume and speed gestures
/// in the gesture arena. The side tap counter never claims an event.
class CinemaSwipeSurface extends StatelessWidget {
  const CinemaSwipeSurface({super.key, required this.seek, required this.size});

  final CinemaSwipeSeek seek;
  final Size size;

  @override
  Widget build(BuildContext context) => Listener(
    behavior: HitTestBehavior.translucent,
    onPointerDown: (e) => seek._down(e.localPosition, size),
    // Once a drag wins the arena Flutter may report pointer cancellation
    // through onHorizontalDragEnd. Discard it before the recognizer runs.
    onPointerCancel: (_) => seek.cancel(),
    onPointerUp: (e) => seek._up(e.localPosition),
    child: GestureDetector(
      behavior: HitTestBehavior.translucent,
      excludeFromSemantics: true,
      dragStartBehavior: DragStartBehavior.down,
      onHorizontalDragUpdate: (e) => seek._move(e.localPosition),
      onHorizontalDragEnd: (_) => seek._end(),
      // Taps and long presses also cause a rejected horizontal drag.
      onHorizontalDragCancel: () => seek._drag = null,
    ),
  );
}

class CinemaSwipeFeedback extends StatelessWidget {
  const CinemaSwipeFeedback({super.key, required this.seek, this.child});

  final CinemaSwipeSeek seek;
  final Widget? child;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: seek,
    child: child,
    builder: (_, preview, fallback) {
      if (preview == null) return fallback ?? const SizedBox.shrink();
      return RepaintBoundary(
        child: NouveauCinemaSeekHud(
          origin: preview.origin,
          position: preview.position,
          duration: preview.duration,
          cancelling: preview.cancelling,
          committed: preview.committed,
        ),
      );
    },
  );
}
