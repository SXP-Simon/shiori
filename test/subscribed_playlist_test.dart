import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:shiori/data/sources/source_http.dart';
import 'package:shiori/data/sources/source_models.dart';
import 'package:shiori/services/player/subscribed_playlist.dart';

void main() {
  final base = Uri.parse('https://video.example/a/b/master.m3u8?ticket=secret');
  final links = <(String, MediaPart, bool)>[];
  PlaylistData parse(String text) => rewriteSubscribedPlaylist(
    utf8.encode('#EXTM3U\n$text'),
    base,
    (remote, part, {required encrypted}) {
      links.add((remote.toString(), part, encrypted));
      return 'http://127.0.0.1:1/${links.length}';
    },
  );
  setUp(links.clear);

  test(
    'rebuilds all renditions and quoted attributes against the final URL',
    () {
      final master = parse('''
#EXT-X-VERSION:6
#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="aud",NAME="日本語",URI="../audio/main.m3u8"
#EXT-X-MEDIA:TYPE=SUBTITLES,GROUP-ID="cc",NAME="中文",URI="//cdn.example/captions.m3u8"
#EXT-X-I-FRAME-STREAM-INF:BANDWIDTH=85000,URI="i.m3u8"
#EXT-X-SESSION-KEY:METHOD=AES-128,URI="/media.key",KEYFORMAT="identity"
#EXT-X-STREAM-INF:BANDWIDTH=900000,CODECS="avc1.42E01E,mp4a.40.2",AUDIO="aud",SUBTITLES="cc"
../1080p.m3u8?s=1,2
''');
      expect(master.live, isFalse);
      expect(links, [
        ('https://video.example/a/audio/main.m3u8', MediaPart.playlist, false),
        ('https://cdn.example/captions.m3u8', MediaPart.playlist, false),
        ('https://video.example/a/b/i.m3u8', MediaPart.playlist, false),
        ('https://video.example/media.key', MediaPart.key, false),
        ('https://video.example/a/1080p.m3u8?s=1,2', MediaPart.playlist, false),
      ]);
      final text = utf8.decode(master.bytes);
      expect(text, contains('CODECS="avc1.42E01E,mp4a.40.2"'));
      expect(text, contains('NAME="中文",URI="http://127.0.0.1:1/2"'));
      expect(text, isNot(contains('.example')));
      expect(text, endsWith('http://127.0.0.1:1/5\n'));
    },
  );

  test(
    'preserves byte ranges, key changes, map and ordinary stream metadata',
    () {
      final vod = parse('''
#EXT-X-TARGETDURATION:10
#EXT-X-MEDIA-SEQUENCE:3
#EXT-X-DISCONTINUITY-SEQUENCE:1
#EXT-X-KEY:METHOD=AES-128,URI="k",IV=0x1234
#EXT-X-MAP:URI="all.mp4",BYTERANGE="108@0"
#EXTINF:9.95,ignore this https://site.invalid/
#EXT-X-BYTERANGE:200@108
all.mp4
#EXT-X-DISCONTINUITY
#EXT-X-KEY:METHOD=NONE
#EXT-X-PROGRAM-DATE-TIME:2026-01-03T09:08:01.001+08:00
#EXTINF:7,
#EXT-X-BYTERANGE:130
all.mp4
#EXT-X-ENDLIST
''');
      expect(vod.live, isFalse);
      expect(links.map((it) => (it.$2, it.$3)), [
        (MediaPart.key, false),
        (MediaPart.init, true),
        (MediaPart.byteRange, true),
        (MediaPart.byteRange, false),
      ]);
      final text = utf8.decode(vod.bytes);
      expect(text, contains('#EXT-X-KEY:METHOD=NONE'));
      expect(text, contains('#EXT-X-BYTERANGE:200@108'));
      expect(text, contains('BYTERANGE="108@0"'));
      expect(text, isNot(contains('ignore this')));
    },
  );

  test('distinguishes ranged parts, plain segments and fMP4 box lengths', () {
    parse(
      '#EXT-X-PART:DURATION=1,URI="part.ts",BYTERANGE="100@200"\n'
      '#EXT-X-PRELOAD-HINT:TYPE=PART,URI="all.ts",BYTERANGE-START=300\n'
      '#EXTINF:3,\nfull.ts\n',
    );
    expect(links.map((e) => e.$2), [
      MediaPart.byteRange,
      MediaPart.byteRange,
      MediaPart.segment,
    ]);
    final moof = Uint8List(1024)
      ..setAll(0, [0, 0, 1, 0, ...ascii.encode('moof')])
      ..[16] = 0x47
      ..[204] = 0x47
      ..[392] = 0x47;
    expect(findDisguisedMpegTsOffset(moof), isNull);
  });

  test(
    'live partial segments, preload hints and rendition reloads remain live',
    () {
      final live = parse('''
#EXT-X-PART-INF:PART-TARGET=0.33
#EXT-X-PART:DURATION=0.3,URI="frame-1.m4s"
#EXT-X-PRELOAD-HINT:TYPE=PART,URI="frame-2.m4s"
#EXT-X-RENDITION-REPORT:URI="lower.m3u8",LAST-MSN=203
''');
      expect(live.live, isTrue);
      expect(links.map((it) => it.$2), [
        MediaPart.segment,
        MediaPart.segment,
        MediaPart.playlist,
      ]);
    },
  );

  test(
    'never exposes schemes, LAN targets, playlist variables or unknown URL tags',
    () {
      for (final value in [
        'file:///tmp/movie.ts',
        'concat:https://site.example/x',
        'crypto+https://site.example/x',
        'data:text/plain,ok',
        'http://site.example/x',
        'https://a:b@site.example/x',
        'https://a.example:4000/x',
        'https://127.0.0.1:443/x',
        'https://[::1]/x',
        '//router.local/x',
        '//10.0.0.1/x',
        '//2130706433/x',
        r'\\localhost\movie.ts',
        r'{$HOST}/movie.ts',
      ]) {
        expect(
          () => parse('#EXTINF:1,\n$value'),
          throwsA(isA<SourceFailure>()),
          reason: value,
        );
        expect(
          () =>
              parse('#EXT-X-KEY:METHOD=AES-128,URI="$value"\n#EXTINF:1,\na.ts'),
          throwsA(isA<SourceFailure>()),
          reason: value,
        );
      }
      expect(links, isEmpty);
    },
  );

  test(
    'rejects conflicting lists, unknown extensions, DRM and ambiguous parsing',
    () {
      for (final input in [
        'https://site.example/legacy.mp4',
        '#EXT-X-STREAM-INF:BANDWIDTH=1\nmaster.m3u8?ticket=secret',
        '#EXT-X-STREAM-INF:BANDWIDTH=1\nv.m3u8\n#EXTINF:1,\na.ts',
        '#EXT-X-STREAM-INF:BANDWIDTH=1',
        '#EXTINF:-1,\na.ts',
        '#EXTINF:3,\n#EXTINF:1,\na.ts',
        for (final tag in [
          'KEY:METHOD=SAMPLE-AES,URI="license"',
          'KEY:METHOD=AES-128,URI="license",KEYFORMAT="vendor"',
          'KEY:METHOD=NONE,URI="extra"',
          'KEY:METHOD=AES-128,URI="first",URI="second"',
          'KEY:METHOD=AES-128,URI="unterminated',
          'KEY:METHOD=AES-128,URI=unquoted',
          'MAP:URI="init",URI="data"',
          'MAP:URI="init",NEXT-URL="site"',
          'MAP:URI="init",BYTERANGE="file://local"',
          'DATERANGE:URI="dest"',
          'CONTENT-STEERING:SERVER-URI="host"',
          'SESSION-DATA:URI="host"',
          'CUSTOM:URI="host"',
          'VERSION:3\u0000URI',
        ])
          '#EXT-X-$tag\n#EXTINF:1,\na.ts',
      ]) {
        expect(
          () => parse(input),
          throwsA(isA<SourceFailure>()),
          reason: input,
        );
      }
      expect(() => parse('a' * 8193), throwsA(isA<SourceFailure>()));
      expect(() => parse('\n' * 64001), throwsA(isA<SourceFailure>()));
      expect(
        () => rewriteSubscribedPlaylist(
          Uint8List(PublicSourceReader.maxBytes + 1),
          base,
          (_, _, {required encrypted}) => '',
        ),
        throwsA(isA<SourceFailure>()),
      );
    },
  );
}
