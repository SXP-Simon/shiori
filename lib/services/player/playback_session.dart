import 'dart:math' as math;

import 'package:shiori/data/sources/source_models.dart';

/// Only candidates matched to this title, season and episode enter the picker.
/// The resource is unique within one episode. The line is a separate, stable
/// key scoped to a provider, site title and channel. Neither contains a URL.
class PlaybackRoute {
  const PlaybackRoute({required this.resource, this.line, this.local = false});

  final String resource;
  final String? line;
  final bool local;
}

class PlaybackAttempt {
  PlaybackAttempt._(this.route);

  final PlaybackRoute route;
  final motion = PlaybackMotion();
}

/// One native origin or one web player. Buffering flags alone never buy
/// more time. Growing media buffers and decoded video do, up to a hard cap
/// between advances of the video clock. Use monotonic time, not timer ticks.
class PlaybackWatchdog {
  PlaybackWatchdog({
    required Duration now,
    required this.startup,
    bool hasVideo = false,
    Duration buffer = Duration.zero,
  }) : _lastPlayback = now,
       _lastData = now,
       _buffer = buffer,
       _seenVideo = hasVideo;

  final Duration startup;
  static const _bufferWait = Duration(seconds: 20);
  static const _rebufferWait = Duration(seconds: 25);
  static const _limit = Duration(seconds: 40);
  static const _step = Duration(milliseconds: 200);
  Duration _lastPlayback;
  Duration _lastData;
  Duration _buffer;
  Duration _position = Duration.zero;
  bool _seenVideo;
  bool _suspended = false;
  bool _waitingForBuffer = false;

  void suspend() => _suspended = true;

  bool stalled({
    required Duration now,
    required Duration position,
    required Duration buffer,
    required bool hasVideo,
    required bool playing,
    required bool buffering,
    required bool started,
  }) {
    if (_suspended) {
      _suspended = false;
      _position = position;
      _buffer = buffer;
      _lastPlayback = _lastData = now;
      _waitingForBuffer = false;
    }
    // A moving audio-only clock cannot establish a successful video route.
    // Allow a fresh deadline after seeking back, not for timestamp jitter.
    if (hasVideo &&
        playing &&
        (!buffering && position >= _position + _step ||
            position + const Duration(seconds: 1) < _position)) {
      _lastPlayback = _lastData = now;
      _position = position;
      _buffer = buffer;
      _waitingForBuffer = false;
    }
    if (hasVideo && !_seenVideo) {
      _seenVideo = true;
      _lastData = now;
    }
    if (buffer >= _buffer + _step) {
      _buffer = buffer;
      _lastData = now;
    }
    // Flipping the buffering flag must neither restart the deadline nor
    // trigger an immediate switch on the way out of a short rebuffer.
    _waitingForBuffer |= buffering || !playing || _lastData > _lastPlayback;
    final grace = started
        ? _rebufferWait
        : _waitingForBuffer
        ? _bufferWait
        : startup;
    return now - _lastPlayback >= _limit || now - _lastData >= grace;
  }
}

/// Monotonic wall time and media time must both advance. A seek, the initial
/// resume position, suspended app or rebuffering cannot satisfy the threshold.
class PlaybackMotion {
  Duration? _clock;
  Duration? _position;
  Duration _elapsed = Duration.zero;

  bool get started => _elapsed > Duration.zero;
  bool get confirmed => _elapsed >= const Duration(seconds: 5);

  void restart() {
    _elapsed = Duration.zero;
    interrupt();
  }

  void interrupt() {
    _clock = null;
    _position = null;
  }

  void sample({
    required Duration now,
    required Duration position,
    required bool playing,
    required bool buffering,
    required double rate,
  }) {
    if (confirmed) return;
    if (!playing ||
        buffering ||
        !rate.isFinite ||
        rate <= 0 ||
        position.isNegative) {
      interrupt();
      return;
    }
    final previous = _clock;
    final from = _position;
    _clock = now;
    _position = position;
    if (previous == null || from == null) return;
    final wall = (now - previous).inMicroseconds;
    final moved = (position - from).inMicroseconds;
    if (wall <= 0 || wall > 2000000 || moved <= 0) return;
    // Allow small timestamp jitter at a video frame boundary.
    if (moved > wall * rate + 180000) return;
    _elapsed += Duration(microseconds: math.min(wall, (moved / rate).round()));
  }
}

/// A screen owns one session per soundtrack. A change of episode discards
/// attempts but keeps successful and temporarily failed lines. No preference
/// or source configuration is written by this class.
class PlaybackSession {
  PlaybackSession({Duration Function()? elapsed})
    : _elapsed = elapsed ?? _clock();

  static Duration Function() _clock() {
    final watch = Stopwatch()..start();
    return () => watch.elapsed;
  }

  static const waitBudget = Duration(seconds: 4);
  final Duration Function() _elapsed;
  Duration get elapsed => _elapsed();
  final _tried = <String>{};
  final _failedResources = <String, SourceIssue>{};
  final _failedLines = <String, SourceIssue>{};
  String? _lastGood;
  PlaybackAttempt? _active;
  Duration _deadline = Duration.zero;

  PlaybackAttempt? get active => _active;
  String? get lastGood => _lastGood;
  bool get hasFailures =>
      _failedLines.isNotEmpty || _failedResources.isNotEmpty;
  bool get attempted => _tried.isNotEmpty;
  bool isCurrent(PlaybackAttempt attempt) => identical(attempt, _active);

  SourceIssue? failure(PlaybackRoute candidate) =>
      _failedResources[candidate.resource] ?? _failedLines[candidate.line];

  void beginEpisode() {
    _active = null;
    _tried.clear();
    _failedResources.clear();
    _deadline = _elapsed() + waitBudget;
  }

  /// Called on a user's explicit recheck or a confirmed network change at
  /// selection time. Never replace a healthy stream due to a network event.
  void recheck() {
    _failedLines.clear();
    beginEpisode();
  }

  /// Leave a pending load while the user edits source settings. This specific
  /// cancellation permits the same resource to be tried again on return.
  void cancel({bool allowRetry = false}) {
    if (allowRetry) _tried.remove(_active?.route.resource);
    _active = null;
  }

  /// Configuration changes invalidate old identities but never promote, reorder
  /// or enable sources. Unchanged lines survive search and selector rebuilds.
  void forgetWhere(bool Function(String line) obsolete) {
    _failedLines.removeWhere((line, _) => obsolete(line));
    if (_lastGood != null && obsolete(_lastGood!)) _lastGood = null;
  }

  /// One bounded wait across *all* candidates of this episode, even when
  /// queries complete out of order. Caller owns the timer and the finite
  /// search deadline. When a supplier has answered, missing episodes are final.
  ({T? route, Duration? wait}) choose<T extends PlaybackRoute>(
    Iterable<T> routes, {
    required bool Function(T candidate) enabled,
    required bool Function(String line) stillSearching,
    String? preferred,
    bool awaitDefault = false,
  }) {
    if (_active != null) return (route: null, wait: null);
    T? first;
    final ready = <String, T>{};
    for (final route in routes) {
      if (!enabled(route) ||
          _tried.contains(route.resource) ||
          failure(route) != null) {
        continue;
      }
      if (route.local) return (route: route, wait: null);
      final key = route.line;
      if (key != null) ready.putIfAbsent(key, () => route);
      first ??= route;
    }
    final remaining = _deadline - _elapsed();
    for (final key in {preferred, _lastGood}) {
      if (key == null || _failedLines.containsKey(key)) continue;
      final match = ready[key];
      if (match != null) return (route: match, wait: null);
      if (first != null && remaining > Duration.zero && stillSearching(key)) {
        return (route: null, wait: remaining);
      }
    }
    // Give the built-in direct source a short head start when other sources
    // race it. Do not repeatedly restart this window on each query result.
    final grace = remaining - waitBudget + const Duration(milliseconds: 1200);
    if (first != null && awaitDefault && grace > Duration.zero) {
      return (route: null, wait: grace);
    }
    return (route: first, wait: null);
  }

  /// Explicit selection is permitted to revisit a failed line. Leaving an
  /// option manually only excludes the old resource for this episode.
  PlaybackAttempt? start(PlaybackRoute route, {bool manual = false}) {
    if (!manual &&
        (_active != null ||
            _tried.contains(route.resource) ||
            failure(route) != null)) {
      return null;
    }
    _tried.add(route.resource);
    return _active = PlaybackAttempt._(route);
  }

  /// Returns true only on the transition to verified playback.
  bool observe(
    PlaybackAttempt attempt, {
    required Duration position,
    required bool playing,
    required bool buffering,
    required double rate,
  }) {
    if (!isCurrent(attempt) || attempt.motion.confirmed) return false;
    attempt.motion.sample(
      now: _elapsed(),
      position: position,
      playing: playing,
      buffering: buffering,
      rate: rate,
    );
    if (!attempt.motion.confirmed) return false;
    _failedResources.remove(attempt.route.resource);
    final key = attempt.route.line;
    if (key != null && !attempt.route.local) {
      _failedLines.remove(key);
      _lastGood = key;
    }
    return true;
  }

  /// Record only playback evidence. No search error, missing episode, rate
  /// limit or cancellation can turn a source off across episodes.
  bool fail(
    PlaybackAttempt attempt,
    SourceIssue reason, {
    Iterable<PlaybackRoute> sameRequest = const [],
  }) {
    if (!isCurrent(attempt)) return false;
    _active = null;
    if (reason == SourceIssue.cancelled || reason == SourceIssue.offline) {
      return true;
    }
    final route = attempt.route;
    _failedResources[route.resource] = reason;
    // Only the current episode is affected. Manual choices still bypass
    // failures, and a recheck or episode change clears this entire map.
    for (final sibling in sameRequest) {
      _failedResources[sibling.resource] = reason;
    }
    final key = route.line;
    if (route.local || key == null) return true;
    switch (reason) {
      case SourceIssue.unavailable:
      case SourceIssue.invalid:
      case SourceIssue.network:
      case SourceIssue.unsupported:
        _failedLines[key] = reason;
        if (key == _lastGood) _lastGood = null;
      default:
        break;
    }
    return true;
  }
}

/// Native playback errors are not shown verbatim. They can contain signed
/// links, access tokens, or local file names.
SourceIssue playbackFailure(String error) {
  final value = error.toLowerCase().replaceAll(
    RegExp(r'(?:https?|file)://\S+'),
    '',
  );
  // Ignore status-like digits in signed URLs, filenames and timestamps.
  final status = RegExp(
    r'(?:^|\bhttp(?:/\d(?:\.\d)?)?(?: error)?[: ]+|\bstatus(?: code)?[: ]+)(401|403|404|410|429)\b',
  ).firstMatch(value)?.group(1);
  if (value.contains('network is unreachable') ||
      value.contains('network is down') ||
      value.contains('internet disconnected') ||
      value.contains('no network connection')) {
    return SourceIssue.offline;
  }
  if (status == '429' || value.contains('too many requests')) {
    return SourceIssue.limited;
  }
  if (status == '401' || status == '403' || value.contains('forbidden')) {
    return SourceIssue.verification;
  }
  if (status == '404' ||
      status == '410' ||
      value.contains('not found') ||
      value.contains('no such file')) {
    return SourceIssue.missing;
  }
  if (value.contains('timed out') || value.contains('timeout')) {
    return SourceIssue.timeout;
  }
  return SourceIssue.unavailable;
}
