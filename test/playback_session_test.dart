import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:shiori/data/sources/source_models.dart';
import 'package:shiori/services/player/playback_environment.dart';
import 'package:shiori/services/player/playback_session.dart';

void main() {
  var now = Duration.zero;
  late PlaybackSession session;
  PlaybackRoute road(String name, {int episode = 1, String? resource}) =>
      PlaybackRoute(resource: resource ?? '$name/$episode', line: name);
  PlaybackRoute? choose(
    List<PlaybackRoute> routes, {
    String? pinned,
    String? disabled,
  }) => session
      .choose(
        routes,
        preferred: pinned,
        enabled: (route) => disabled == null || route.line != disabled,
        stillSearching: (_) => false,
      )
      .route;

  bool tick(
    PlaybackAttempt attempt,
    int milliseconds, {
    bool playing = true,
    bool buffering = false,
    int advance = 500,
    double rate = 1,
  }) {
    now += Duration(milliseconds: advance);
    return session.observe(
      attempt,
      position: Duration(milliseconds: milliseconds),
      playing: playing,
      buffering: buffering,
      rate: rate,
    );
  }

  void play(PlaybackAttempt attempt) {
    for (var i = 0; i < 10; i++) {
      expect(tick(attempt, i * 500), isFalse);
    }
    expect(tick(attempt, 5000), isTrue);
  }

  setUp(() {
    now = Duration.zero;
    session = PlaybackSession(elapsed: () => now)..beginEpisode();
  });

  test('3645: A, B fail, C plays, C fails next episode, D carries on', () {
    List<PlaybackRoute> episode(int n) => [
      for (final key in ['A', 'B', 'C', 'D']) road(key, episode: n),
    ];
    final first = episode(1);
    for (final key in ['A', 'B']) {
      final attempt = session.start(choose(first)!)!;
      expect(attempt.route.line, key);
      expect(session.fail(attempt, SourceIssue.unavailable), isTrue);
    }
    final third = session.start(choose(first)!)!;
    expect(third.route.line, 'C');
    expect(session.lastGood, isNull);
    play(third);
    expect(session.lastGood, 'C');
    session.beginEpisode();
    final second = episode(2).reversed.toList();
    final next = session.start(choose(second, pinned: 'A')!)!;
    expect(next.route.resource, 'C/2');
    expect(session.fail(next, SourceIssue.invalid), isTrue);
    expect(session.lastGood, isNull);
    final fallback = session.start(choose(second)!)!;
    expect(fallback.route.line, 'D');
    play(fallback);
    session.beginEpisode();
    expect(choose(episode(3))?.resource, 'D/3');
    expect(choose(episode(3).take(3).toList()), isNull);
    session.beginEpisode();
    expect(choose(episode(1))?.resource, 'D/1');
    expect(PlaybackSession().lastGood, isNull);
  });

  test(
    'same channel label on another source or a different title is independent',
    () {
      final current = road('site/title/one');
      final other = road('site/title/two');
      final missing = session.start(current)!;
      session.fail(missing, SourceIssue.network);
      session.beginEpisode();
      expect(session.failure(current), SourceIssue.network);
      expect(choose([current, other]), same(other));
      expect(choose([road('site/other/one')]), isNotNull);
      expect(choose([road('another/title/one')]), isNotNull);
      session.forgetWhere((key) => key.startsWith('site/'));
      expect(choose([current]), same(current));
      play(session.start(other)!);
      session.forgetWhere((key) => key.startsWith('site/'));
      expect(session.lastGood, isNull);
    },
  );

  test('ambiguous lines fail only per resource, and are never remembered', () {
    const one = PlaybackRoute(resource: 'episode/first');
    const two = PlaybackRoute(resource: 'episode/second');
    session.fail(session.start(one)!, SourceIssue.unavailable);
    expect(choose([one, two]), same(two));
    play(session.start(two)!);
    expect(session.lastGood, isNull);
    session.beginEpisode();
    expect(choose([one, two]), same(one));
  });

  test('local, disabled, pinned, remembered, ordered and missing episode', () {
    final first = road('first');
    final pinned = road('pin');
    final good = road('good');
    const local = PlaybackRoute(resource: 'cached', local: true);
    play(session.start(good)!);
    session.beginEpisode();
    expect(choose([first, good, pinned, local], pinned: 'pin'), same(local));
    expect(choose([first, good, pinned], pinned: 'pin'), same(pinned));
    expect(
      choose([first, good, pinned], pinned: 'pin', disabled: 'pin'),
      same(good),
    );
    expect(choose([first, good, pinned], disabled: 'good'), same(first));
    expect(choose([first]), same(first));
    expect(session.failure(good), isNull);
    play(session.start(local)!);
    session.beginEpisode();
    expect(choose([first, good]), same(good));
  });

  test('leaving a source manually never implies it failed or became a pin', () {
    final one = road('A');
    final two = road('B');
    final a = session.start(one)!;
    expect(session.start(two), isNull);
    final b = session.start(two, manual: true)!;
    expect(session.fail(a, SourceIssue.invalid), isFalse);
    expect(session.failure(one), isNull);
    expect(session.lastGood, isNull);
    session.fail(b, SourceIssue.network);
    expect(choose([one, two]), isNull);
    session.beginEpisode();
    expect(choose([one, two]), same(one));
  });

  test(
    'exhaustion stops; direct retry requires success, recheck keeps last good',
    () {
      final one = road('A');
      final two = road('B');
      for (final source in [one, two]) {
        session.fail(session.start(source)!, SourceIssue.unavailable);
      }
      for (var i = 0; i < 4; i++) {
        expect(choose([one, two]), isNull);
      }
      session.beginEpisode();
      expect(session.start(one), isNull);
      final manual = session.start(one, manual: true)!;
      expect(session.failure(one), isNotNull);
      play(manual);
      expect(session.failure(one), isNull);
      expect(session.failure(two), isNotNull);
      session.recheck();
      expect(session.hasFailures, isFalse);
      expect(choose([two, one]), same(one));
      expect(choose([two, one], pinned: 'B'), same(two));
    },
  );

  test('file, site checks, throttling and timeout do not poison the line', () {
    final source = road('A');
    for (final issue in [
      SourceIssue.limited,
      SourceIssue.verification,
      SourceIssue.timeout,
      SourceIssue.blocked,
      SourceIssue.missing,
    ]) {
      session.fail(session.start(source)!, issue);
      expect(session.failure(source), issue);
      session.beginEpisode();
      expect(session.failure(source), isNull);
    }
    for (final issue in [SourceIssue.offline, SourceIssue.cancelled]) {
      session.fail(session.start(source)!, issue);
      expect(session.hasFailures, isFalse);
      session.beginEpisode();
      expect(choose([source]), same(source));
    }
  });

  test('failed lookup receives a bounded wait only while truly pending', () {
    final good = road('C');
    final first = road('A');
    final other = road('B');
    play(session.start(good)!);
    session.beginEpisode();
    ({PlaybackRoute? route, Duration? wait}) pick(
      List<PlaybackRoute> routes, {
      bool pending = true,
      String? pin,
    }) => session.choose(
      routes,
      preferred: pin,
      enabled: (_) => true,
      stillSearching: (_) => pending,
    );
    expect(pick([first, other]).wait, PlaybackSession.waitBudget);
    now += const Duration(seconds: 3);
    expect(pick([first, other], pin: 'D').wait, const Duration(seconds: 1));
    expect(pick([first, other], pending: false).route, same(first));
    expect(pick([first, other, good]).route, same(good));
    now += const Duration(seconds: 1);
    expect(pick([first, other]).route, same(first));
    session.fail(session.start(first)!, SourceIssue.unavailable);
    expect(pick([first, other]).route, same(other));
    expect(pick([first, other, good]).route, same(good));
    expect(session.failure(good), isNull);
  });

  test(
    'old attempt, episode or changed environment cannot overwrite playback',
    () {
      final one = road('A');
      final two = road('B');
      final first = session.start(one)!;
      session.beginEpisode();
      final second = session.start(one)!;
      expect(session.fail(first, SourceIssue.invalid), isFalse);
      session.recheck();
      final retry = session.start(two)!;
      for (var i = 0; i < 15; i++) {
        expect(tick(second, i * 500), isFalse);
      }
      expect(session.lastGood, isNull);
      expect(session.fail(second, SourceIssue.invalid), isFalse);
      expect(session.active, same(retry));
      session.cancel();
      expect(session.fail(retry, SourceIssue.invalid), isFalse);
      expect(session.hasFailures, isFalse);
    },
  );

  test(
    'position jumps, pauses, stalls, buffering, backtracking do not earn time',
    () {
      final active = session.start(road('A'))!;
      expect(tick(active, 500000), isFalse); // Initial resume.
      expect(tick(active, 555000), isFalse); // Large forward seek.
      expect(tick(active, 555000, advance: 5000), isFalse);
      expect(tick(active, 400000), isFalse);
      expect(tick(active, 401000, playing: false), isFalse);
      expect(tick(active, 401500), isFalse);
      expect(tick(active, 402000, buffering: true), isFalse);
      expect(tick(active, 402500), isFalse);
      expect(tick(active, 403000, advance: 9000), isFalse);
      expect(active.motion.started, isFalse);
      for (var i = 1; i < 10; i++) {
        expect(tick(active, 403000 + i * 1000, rate: 2), isFalse);
      }
      expect(tick(active, 413000, rate: 2), isTrue);
      expect(tick(active, 414000, rate: 2), isFalse);
      expect(session.lastGood, 'A');
    },
  );

  test('native failures distinguish common conditions and hide raw text', () {
    expect(playbackFailure('tcp: Network is unreachable'), SourceIssue.offline);
    expect(playbackFailure('HTTP 404'), SourceIssue.missing);
    expect(playbackFailure('HTTP 429'), SourceIssue.limited);
    expect(playbackFailure('HTTP error 410'), SourceIssue.missing);
    expect(playbackFailure('status code: 403'), SourceIssue.verification);
    expect(
      playbackFailure('error loading https://example.org/404/seg?key=4010123'),
      SourceIssue.unavailable,
    );
    expect(playbackFailure('403 Forbidden'), SourceIssue.verification);
    expect(playbackFailure('timed out'), SourceIssue.timeout);
    expect(playbackFailure('bad stream'), SourceIssue.unavailable);
  });

  testWidgets('interface switch must be stable; transient loss is ignored', (
    tester,
  ) async {
    final values = <String?>[
      'wifi',
      null,
      'mobile',
      'wifi',
      'mobile',
      'mobile',
      'mobile',
    ];
    final env = PlaybackEnvironment(sample: () async => values.removeAt(0));
    Future<bool> poll() async {
      final value = env.changed();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      return value;
    }

    expect(await poll(), isFalse);
    expect(await poll(), isFalse);
    expect(await poll(), isFalse);
    expect(await poll(), isTrue);
    expect(await poll(), isFalse);
    expect(await poll(), isFalse); // Interface inspection unavailable.
  });

  testWidgets('a late network result cannot revoke a newer decision', (
    tester,
  ) async {
    final first = Completer<String?>();
    var calls = 0;
    final env = PlaybackEnvironment(
      sample: () => ++calls == 1 ? first.future : Future.value('wifi'),
    );
    final old = env.changed();
    expect(await env.changed(), isFalse);
    first.complete('mobile');
    expect(await old, isFalse);
    expect(await env.changed(), isFalse);
  });
}
