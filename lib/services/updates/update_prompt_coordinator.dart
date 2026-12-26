import 'dart:async';

import 'package:shiori/services/updates/update_controller.dart';

/// Lifecycle-safe coordinator ensuring an automatic update prompt is only
/// presented when the root route is visible, foregrounded, and idle (never
/// interrupting playback in TheaterScreen or open sheets).
class UpdatePromptCoordinator {
  UpdatePromptCoordinator({
    required this.controller,
    required this.ready,
    required this.present,
    this.retryDelay = const Duration(milliseconds: 400),
  }) {
    controller.addListener(evaluate);
    evaluate();
  }

  final UpdateController controller;
  final bool Function() ready;
  final Future<void> Function(UpdateNotice notice) present;
  final Duration retryDelay;

  Timer? _timer;
  bool _disposed = false;
  bool _presenting = false;
  int _handledSequence = 0;

  void evaluate() {
    if (_disposed || _presenting || _timer?.isActive == true) return;
    final notice = controller.notice;
    if (notice == null || notice.sequence <= _handledSequence) return;
    _timer = Timer(Duration.zero, _attempt);
  }

  Future<void> _attempt() async {
    if (_disposed || _presenting) return;
    final candidate = controller.notice;
    if (candidate == null || candidate.sequence <= _handledSequence) return;
    if (!ready()) {
      _timer = Timer(retryDelay, _attempt);
      return;
    }
    _handledSequence = candidate.sequence;
    if (!controller.claimNotice(candidate)) return;
    _presenting = true;
    try {
      await present(candidate);
    } catch (_) {
      // Never crash if navigator tears down while presenting.
    } finally {
      _presenting = false;
      evaluate();
    }
  }

  void dispose() {
    _disposed = true;
    _timer?.cancel();
    controller.removeListener(evaluate);
  }
}
