import 'package:flutter_test/flutter_test.dart';
import 'package:shiori/services/player/playback_session.dart';
import 'package:shiori/ui/player/web_player.dart';

void main() {
  Duration seconds(int n) => Duration(seconds: n);
  late PlaybackWatchdog probe;
  setUp(() {
    probe = PlaybackWatchdog(now: Duration.zero, startup: seconds(10));
  });
  bool check(
    int time, {
    int position = 0,
    int buffer = 0,
    bool video = false,
    bool buffering = false,
    bool started = false,
  }) => probe.stalled(
    now: seconds(time),
    position: seconds(position),
    buffer: seconds(buffer),
    hasVideo: video,
    playing: true,
    buffering: buffering,
    started: started,
  );

  test('a URL and an audio clock alone never extend startup', () {
    expect(check(9, position: 9), isFalse);
    expect(check(10, position: 10), isTrue);
  });

  test('buffer growth without frames has one hard limit', () {
    for (var i = 1; i < 40; i++) {
      expect(check(i, buffer: i, buffering: true), isFalse);
    }
    expect(check(40, buffer: 40, buffering: true), isTrue);
  });

  test('a flapping buffer cannot keep buying another grace period', () {
    for (var i = 1; i < 22; i++) {
      expect(check(i, buffer: i.isEven ? 3 : 0, buffering: i.isOdd), isFalse);
    }
    expect(check(22, buffer: 2, buffering: false), isTrue);
  });

  test('a late first frame and then steady video recover naturally', () {
    expect(check(9, buffering: true), isFalse);
    expect(check(18, buffer: 3), isFalse);
    expect(check(32, video: true, buffer: 3), isFalse);
    for (var i = 1; i < 55; i++) {
      expect(check(32 + i, video: true, position: i, started: true), isFalse);
    }
    expect(check(110, video: true, position: 54, started: true), isFalse);
    expect(check(111, video: true, position: 54, started: true), isTrue);
  });

  test('a pause and a backwards seek both retain a recovery window', () {
    expect(check(1, video: true, position: 90), isFalse);
    probe.suspend();
    expect(check(900, video: true, position: 90, started: true), isFalse);
    expect(check(921, video: true, position: 20, started: true), isFalse);
    expect(check(945, video: true, position: 20, started: true), isFalse);
    expect(check(946, video: true, position: 20, started: true), isTrue);
  });

  test('missing WebView metadata cannot suppress startup timeout', () {
    expect(WebVideoSample.parse(''), isNull);
    expect(WebVideoSample.parse('frame'), isNull);
    final empty = WebVideoSample.parse('0|NaN|1|1|0|0|0|0|0|0|0')!;
    expect(empty.duration, Duration.zero);
    expect(empty.hasFrame, isFalse);
    expect(empty.userPaused, isFalse);
    expect(empty.buffering, isTrue);
    final audio = WebVideoSample.parse('1|Infinity|1|0|4|0|0|0|2|0|1')!;
    expect(audio.duration, Duration.zero);
    expect(audio.hasFrame, isFalse);
    expect(audio.playing, isTrue);
    final failed = WebVideoSample.parse('0|NaN|1|1|0|0|1|0|0|0|0')!;
    expect(failed.failed, isTrue);
  });

  test('WebView distinguishes user pause, playback, seeking and end', () {
    final paused = WebVideoSample.parse('7.5|55|1|1|3|0|0|1|10|0|1')!;
    expect(paused.userPaused, isTrue);
    expect(paused.position, const Duration(milliseconds: 7500));
    expect(paused.buffer, seconds(10));
    final active = WebVideoSample.parse('8|55|1.5|0|4|0|0|1|11|0|1')!;
    expect(active.playing, isTrue);
    expect(active.hasFrame, isTrue);
    expect(active.rate, 1.5);
    expect(active.buffering, isFalse);
    final seek = WebVideoSample.parse('18|55|1|0|4|0|0|1|20|1|1')!;
    expect(seek.buffering, isTrue);
    final end = WebVideoSample.parse('55|55|1|1|4|1|0|1|55|0|1')!;
    expect(end.userPaused, isFalse);
    expect(end.ended, isTrue);
  });
}
