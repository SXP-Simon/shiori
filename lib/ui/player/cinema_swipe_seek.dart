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

  // A direct timeline preview leaves playback running, and does not mount
  // the swipe HUD. Both gestures must suspend automatic section jumps.
  final _timelinePointers = <int>{};
  bool get previewing => visible.value || _timelinePointers.isNotEmpty;
  bool get dragging =>
      (value != null && !value!.committed) || _timelinePointers.isNotEmpty;
  void beginTimeline(int pointer) => _timelinePointers.add(pointer);
  void endTimeline(int pointer) => _timelinePointers.remove(pointer);

  final Player player;
  final ValueChanged<Duration> seekTo;
  final bool Function() available;
  Timer? _hide;
  // A route-local pending tap must not pair across a source change, lock
  // or lifecycle interruption, even when there is no visible seek preview.
  int _generation = 0;
  int get generation => _generation;
  ({Offset point, Size size, Duration origin, Duration duration})? _drag;

  void _down(Offset point, Size size) {
    final busy = _drag != null;
    _hide?.cancel();
    value = null;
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

  /// Repeated side taps accumulate even before the decoder reports a new
  /// position. Use the same bounds and feedback as a horizontal swipe.
  Duration? skip(int seconds, {Duration? from}) {
    final state = player.state;
    if (!available() || state.duration <= Duration.zero) return null;
    final origin = from ?? state.position;
    final target = boundedTarget(
      origin,
      origin + Duration(seconds: seconds),
      state.duration,
    );
    if (target != origin) _commit(origin, target, state.duration);
    return target;
  }

  Duration boundedTarget(Duration origin, Duration target, Duration duration) {
    if (target.isNegative) return Duration.zero;
    if (duration <= Duration.zero) return target;
    // A paused seek to EOF can trigger auto-next. Stay on the last frame.
    var end = duration;
    if (!player.state.playing && target > origin) {
      final lastFrame = end - const Duration(milliseconds: 100);
      end = lastFrame < origin ? origin : lastFrame;
    }
    return target > end ? end : target;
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
    value = (
      origin: drag.origin,
      position: boundedTarget(drag.origin, drag.origin + offset, drag.duration),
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
    _hide?.cancel();
    _hide = Timer(const Duration(milliseconds: 550), () => value = null);
    seekTo(target);
  }

  void cancel() {
    _generation++;
    _timelinePointers.clear();
    _drag = null;
    _hide?.cancel();
    _hide = null;
    value = null;
  }

  @override
  void dispose() {
    _hide?.cancel();
    visible.dispose();
    super.dispose();
  }
}

/// Compete with taps, vertical drags and speed holds only inside the safe area.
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
