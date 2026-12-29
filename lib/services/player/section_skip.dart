import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:shiori/models/playback_sections.dart';
import 'package:shiori/services/player/episode_sections.dart';

enum SkipNotice { offer, countdown, undo, filtered, forwarded }

typedef SkipPrompt = ({
  SkipNotice notice,
  SectionKind? kind,
  int seconds,
  bool controlsOnly,
});

/// One instance per theater, shared by the embedded and fullscreen surfaces.
/// There is no timer that can fire a seek behind another route. Only new
/// samples of *playing* video can advance a countdown.
class SectionSkip extends ValueNotifier<SkipPrompt?> {
  SectionSkip() : super(null);

  static const _wait = Duration(seconds: 5);
  static const _offer = Duration(seconds: 5);
  static const _undoTime = Duration(seconds: 6);
  static const _brief = Duration(milliseconds: 1600);

  List<PlaybackSection> _sections = const [];
  List<Duration> _cuts = const [];
  // A late chapter read can replace a site/community interval. Keep user
  // decisions per song even if its provider or endpoints change slightly.
  final _dismissed = <Object>{};
  final _manualOnly = <Object>{};
  Object _key(PlaybackSection s) => s.kind == SectionKind.ad ? s : s.kind;
  final _announced = <Duration>{};
  SkipSettings _settings = const SkipSettings();
  PlaybackSection? _active;
  Timer? _hideBrief;
  Duration? _lastClock;
  Duration? _previous;
  // A menu or new timing metadata can hide the undo prompt before the
  // decoder reports the skip. Tracking must retain the original clock.
  ({Duration origin, Duration end})? _lastSkip;
  Duration? get _returnTo =>
      value?.notice == SkipNotice.undo ? _lastSkip?.origin : null;
  Duration _shown = Duration.zero;
  bool _seeking = false;
  bool _manualSeekPending = false;
  Duration? _undoTarget;

  @override
  void dispose() {
    _hideBrief?.cancel();
    super.dispose();
  }

  void reset() {
    _hideBrief?.cancel();
    value = null;
    _sections = const [];
    _cuts = const [];
    _dismissed.clear();
    _manualOnly.clear();
    _announced.clear();
    _active = null;
    _lastClock = _previous = null;
    _lastSkip = null;
    _shown = Duration.zero;
    _seeking = false;
    _manualSeekPending = false;
    _undoTarget = null;
  }

  void configure({
    required Duration duration,
    required SkipSettings settings,
    required Iterable<PlaybackSection> sections,
    List<Duration> cuts = const [],
  }) {
    _settings = settings;
    _cuts = cuts;
    final candidates = sections.where(
      (s) =>
          settings.mode(s.kind) != SkipMode.off && usableSection(s, duration),
    );
    final chosen = <PlaybackSection>[];
    for (final kind in SectionKind.values) {
      final matches = candidates.where((s) => s.kind == kind).toSet();
      if (kind == SectionKind.ad) {
        chosen.addAll(matches);
        continue;
      }
      // Prefer timings from the current file. Multiple conflicting ranges
      // from one origin are ambiguous and cannot authorize a jump.
      for (final source in SectionSource.values) {
        final group = matches.where((s) => s.source == source);
        if (group.isEmpty) continue;
        if (group.length == 1) chosen.add(group.single);
        break;
      }
    }
    _sections = chosen
        .where(
          (s) => !chosen.any(
            (other) => other != s && other.start < s.end && other.end > s.start,
          ),
        )
        .toList();
    if (_active != null && !_sections.contains(_active)) _clear();
  }

  void _acknowledge(SkipNotice notice, {int seconds = 0}) {
    _clear();
    value = (
      notice: notice,
      kind: notice == SkipNotice.filtered ? SectionKind.ad : null,
      seconds: seconds,
      controlsOnly: false,
    );
    // Passive messages expire even if the viewer is paused.
    _hideBrief = Timer(_brief, _clear);
  }

  void _clear() {
    _hideBrief?.cancel();
    _active = null;
    _shown = Duration.zero;
    value = null;
  }

  /// Pause the clock even if no more position events arrive during a stall.
  void pause() => _lastClock = null;

  void manualSeek({int? forwardSeconds}) {
    _lastSkip = null;
    _undoTarget = null;
    _seeking = true;
    _manualSeekPending = true;
    if (forwardSeconds != null && forwardSeconds > 0) {
      _acknowledge(SkipNotice.forwarded, seconds: forwardSeconds);
    } else {
      _clear();
    }
  }

  void dismiss() {
    if (_active != null) _dismissed.add(_key(_active!));
    _clear();
  }

  /// The position reached before skipping a section that ends at EOF.
  Duration? terminalOrigin(Duration duration) =>
      _lastSkip?.end == duration ? _lastSkip?.origin : null;

  /// Use the actual position for undo, including a manual jump in the middle
  /// of a song. Rewinding before [section.start] later will re-arm it.
  Duration? activate(Duration position) {
    final section = _active;
    if (section == null) return null;
    if (_returnTo case final target?) {
      _undoTarget = target;
      _lastSkip = null;
      _clear();
      return target;
    }
    if (position < section.start ||
        position + const Duration(seconds: 1) >= section.end) {
      return null;
    }
    _dismissed.add(_key(section));
    _lastSkip = (origin: position, end: section.end);
    _shown = Duration.zero;
    value = (
      notice: SkipNotice.undo,
      kind: section.kind,
      seconds: 0,
      controlsOnly: false,
    );
    return section.end;
  }

  void seekFailed() {
    _lastSkip = null;
    _undoTarget = null;
    _manualSeekPending = false;
    if (_active != null) {
      _dismissed.remove(_key(_active!));
      _manualOnly.add(_key(_active!));
    }
    _clear();
  }

  Duration? sample({
    required Duration now,
    required Duration position,
    required bool visible,
    required bool playing,
    required double rate,
  }) {
    final previous = _previous;
    final clock = _lastClock;
    _previous = position;
    _lastClock = playing && visible ? now : null;
    // Playing an ended file can restart it without a manual seek.
    if (_lastSkip case final skip?
        when position + const Duration(seconds: 1) < skip.origin) {
      _lastSkip = null;
      if (value?.notice == SkipNotice.undo) _clear();
    }
    if (_sections.isEmpty && _cuts.isEmpty && value == null) {
      _manualSeekPending = false;
      _seeking = false;
      _undoTarget = null;
      return null;
    }

    final elapsed = clock == null ? Duration.zero : now - clock;
    final delta = previous == null ? Duration.zero : position - previous;
    final validRate = rate.isFinite && rate > 0 && rate <= 4;
    final rewound = delta < const Duration(milliseconds: -200);
    final wasManualSeek = _manualSeekPending;
    final jumped =
        _seeking ||
        rewound ||
        (delta > const Duration(seconds: 1) &&
            (clock == null ||
                !validRate ||
                delta > elapsed * rate + const Duration(milliseconds: 450)));
    _seeking = false;
    _manualSeekPending = false;

    final isUndoLanding =
        _undoTarget != null &&
        (position - _undoTarget!).abs() <= const Duration(seconds: 2);
    if (jumped || rewound) {
      _undoTarget = null;
    }
    if ((wasManualSeek || rewound) && !isUndoLanding) {
      for (final section in _sections) {
        final key = _key(section);
        if (position < section.start) {
          _dismissed.remove(key);
          _manualOnly.remove(key);
        } else if (position + const Duration(seconds: 1) < section.end) {
          _dismissed.remove(key);
          _manualOnly.add(key);
        }
      }
    }

    final moving =
        playing &&
        visible &&
        !jumped &&
        validRate &&
        elapsed > Duration.zero &&
        elapsed <= const Duration(seconds: 2) &&
        delta > Duration.zero;
    if (moving) {
      _shown += Duration(
        microseconds: math.min(
          elapsed.inMicroseconds,
          (delta.inMicroseconds / rate).round(),
        ),
      );
    }
    if (!visible) {
      if (_active != null) _manualOnly.add(_key(_active!));
      _clear();
      return null;
    }

    if (_returnTo != null) {
      if (_shown >= _undoTime) _clear();
      return null;
    }
    if (value?.notice == SkipNotice.forwarded ||
        value?.notice == SkipNotice.filtered) {
      if (_shown < _brief) return null;
      _clear();
    }
    if (playing && !jumped) {
      for (final point in _cuts) {
        if (position >= point &&
            position - point <= _brief &&
            (previous == null || previous <= point) &&
            _announced.add(point)) {
          _acknowledge(SkipNotice.filtered);
          return null;
        }
      }
    }

    for (final section in _sections) {
      if (_dismissed.contains(_key(section)) ||
          position + const Duration(seconds: 1) >= section.end) {
        continue;
      }
      final until = section.start - position;
      final inRange = until <= Duration.zero;
      final eligible =
          _settings.mode(section.kind) == SkipMode.automatic &&
          section.source != SectionSource.estimate;
      if (!inRange && (!eligible || !validRate || until > _wait * rate)) {
        continue;
      }
      if ((jumped && inRange) ||
          (_active != section && until < const Duration(seconds: -1))) {
        // Late identification, an explicit seek or a resume inside a song
        // must never pull the viewer out of it.
        _manualOnly.add(_key(section));
      } else if (jumped && _active == section) {
        _shown = Duration.zero;
      }
      final auto = eligible && !_manualOnly.contains(_key(section));
      if (!inRange && !auto) continue;
      if (_active != section) {
        _active = section;
        _shown = Duration.zero;
      }
      if (auto && inRange && moving && _shown >= _wait) {
        return activate(position);
      }
      final remaining = auto && validRate
          ? math.max(
              (_wait - _shown).inMilliseconds,
              (until.inMilliseconds / rate).round(),
            )
          : 0;
      value = (
        notice: auto ? SkipNotice.countdown : SkipNotice.offer,
        kind: section.kind,
        seconds: auto ? math.max(1, (remaining / 1000).ceil()) : 0,
        controlsOnly: !auto && _shown >= _offer,
      );
      return null;
    }
    if (_active != null) _clear();
    return null;
  }
}
