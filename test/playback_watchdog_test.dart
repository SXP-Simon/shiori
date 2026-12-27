import 'package:flutter_test/flutter_test.dart';
import 'package:shiori/models/anime_models.dart';
import 'package:shiori/services/player/playback_session.dart';
import 'package:shiori/ui/player/web_player.dart';

void main() {
  test('Web has no aliases and the generic page can only serve SUB', () {
    WatchSession session(AudioTrack audio) => WatchSession(
      animeSlug: 'test',
      watchUrl: 'https://9anime.ms/watch/test/1',
      enTitle: 'test',
      jpTitle: '',
      episodeNumber: 1,
      episodeTitle: '',
      lang: audio,
    );
    const mirror = 'https://tryembed.site/1';
    final sub = session(AudioTrack.sub);
    expect(webPlaybackPages(sub), {'main': sub.watchUrl});
    expect(webPlaybackPages(session(AudioTrack.dub)), isEmpty);
    expect(
      webPlaybackPages(
        sub,
        embeds: const {
          'main': 'https://untrusted.example/1',
          'backup': mirror,
          'second': mirror,
        },
      ),
      {'backup': mirror},
    );
    expect(
      webPlaybackPages(
        sub,
        embeds: const {
          'main': mirror,
          'backup': mirror,
          'second': 'https://megaplay.buzz/2',
        },
      ),
      {'main': mirror, 'second': 'https://megaplay.buzz/2'},
    );
  });

  Duration seconds(int n) => Duration(seconds: n);
  late PlaybackWatchdog probe;
  setUp(() {
    probe = PlaybackWatchdog(now: Duration.zero);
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
    expect(check(5, position: 5), isFalse);
    expect(check(6, position: 6), isTrue);
  });

  test('buffer growth without frames has one hard limit', () {
    for (var i = 1; i < 12; i++) {
      expect(check(i, buffer: i, buffering: true), isFalse);
    }
    expect(check(12, buffer: 12, buffering: true), isTrue);
  });

  test('a flapping buffer cannot keep buying another grace period', () {
    for (var i = 1; i < 8; i++) {
      expect(check(i, buffer: i.isEven ? 3 : 0, buffering: i.isOdd), isFalse);
    }
    expect(check(8, buffer: 2, buffering: false), isTrue);
  });

  test('a late first frame and then steady video recover naturally', () {
    expect(check(4, buffering: true), isFalse);
    expect(check(5, buffer: 3), isFalse);
    expect(check(10, video: true, buffer: 3), isFalse);
    for (var i = 1; i < 55; i++) {
      expect(check(10 + i, video: true, position: i, started: true), isFalse);
    }
    expect(check(71, video: true, position: 54, started: true), isFalse);
    expect(check(72, video: true, position: 54, started: true), isTrue);
  });

  test('a pause and a backwards seek both retain a recovery window', () {
    expect(check(1, video: true, position: 90), isFalse);
    probe.suspend();
    expect(check(900, video: true, position: 90, started: true), isFalse);
    expect(check(907, video: true, position: 20, started: true), isFalse);
    expect(check(914, video: true, position: 20, started: true), isFalse);
    expect(check(915, video: true, position: 20, started: true), isTrue);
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
