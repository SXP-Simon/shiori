import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:shiori/data/sources/source_models.dart';
import 'package:shiori/models/playback_sections.dart';
import 'package:shiori/services/player/hls_sections.dart';
import 'package:shiori/services/player/subscribed_playlist.dart';

Uint8List _videoPts(int ticks) {
  final data = Uint8List(3 * 188);
  data[188] = data[376] = 0x47;
  data.setAll(0, [
    0x47,
    0x41,
    0x11,
    0x30,
    1,
    0,
    0,
    0,
    1,
    0xe0,
    0,
    0,
    0x80,
    0x80,
    5,
    0x21 | ((ticks >> 29) & 14),
    (ticks >> 22) & 255,
    (ticks >> 14) & 254 | 1,
    (ticks >> 7) & 255,
    (ticks << 1) & 254 | 1,
  ]);
  return data;
}

String _screen(String data) => utf8.decode(
  rewriteSubscribedPlaylist(
    utf8.encode(data),
    Uri.parse('https://media.example/show.m3u8'),
    (uri, part, {required encrypted}) => uri.pathSegments.last,
  ).bytes,
);

const _show = '''#EXTM3U
#EXT-X-TARGETDURATION:20
#EXTINF:20,
scene.ts
#EXT-X-DISCONTINUITY
#EXTINF:5,
spot.ts
#EXT-X-DISCONTINUITY
#EXTINF:20,
after.ts
#EXT-X-ENDLIST
''';

const _marked = '''#EXTM3U
#EXT-X-TARGETDURATION:600
#EXTINF:12.5,
cold.ts
#EXT-X-CUE-OUT:DURATION=15
#EXT-X-DISCONTINUITY
#EXTINF:10,
ad1.ts
#EXT-X-CUE-OUT-CONT:10/15
#EXTINF:5,
ad2.ts
#EXT-X-CUE-IN
#EXT-X-DISCONTINUITY
#EXTINF:45,Opening
intro1.ts
#EXTINF:45,OP
intro2.ts
#EXTINF:600,https://media.example/private
story.ts
#EXTINF:90,ED
ending.ts
#EXTINF:12.5,
teaser.ts
#EXT-X-ENDLIST
''';

void main() {
  test(
    'extracts a 33-bit video clock, checking sync, flags and adaptation',
    () {
      final data = _videoPts(90000 * 56000);
      expect(firstVideoTimestamp(data), const Duration(seconds: 56000));
      expect(
        firstVideoTimestamp(Uint8List.fromList([0xff, 0xd8, 0xff, ...data])),
        const Duration(seconds: 56000),
      );
      for (final (index, bad) in [
        (0, 0),
        (1, 0x81),
        (3, 0x90),
        (4, 254),
        (9, 0xc0),
        (12, 0xb0),
        (13, 0xc0),
        (13, 0),
        (14, 200),
        (14, 3),
        (15, 0x31),
        (15, 0x11),
        (17, 0),
        (19, 0),
      ]) {
        expect(
          firstVideoTimestamp(Uint8List.fromList(data)..[index] = bad),
          isNull,
          reason: 'byte $index',
        );
      }
    },
  );

  test(
    'paired boundaries retain a cold open and rebase OP/ED and teaser',
    () async {
      final parsed = _screen(_marked);
      expect(parsed, isNot(contains('private')));
      expect(parsed, isNot(contains('CUE-OUT-CONT')));
      final result = await reviewHls(parsed, allowEdits: true);
      final text = result.replacement!;
      expect(text, isNot(contains('ad1.ts')));
      expect(text, isNot(contains('ad2.ts')));
      expect(text, isNot(contains('CUE-')));
      expect('#EXT-X-DISCONTINUITY'.allMatches(text), hasLength(1));
      for (final name in [
        'cold',
        'intro1',
        'intro2',
        'story',
        'ending',
        'teaser',
      ]) {
        expect(text, contains('$name.ts'));
      }
      expect(result.timeline!.duration, const Duration(seconds: 805));
      expect(result.timeline!.cuts, [const Duration(milliseconds: 12500)]);
      expect(
        result.timeline!.sections.map(
          (s) => (s.kind, s.start.inMilliseconds, s.end.inMilliseconds),
        ),
        [
          (SectionKind.opening, 12500, 102500),
          (SectionKind.ending, 702500, 792500),
        ],
      );
    },
  );

  test('no unscreened URLs are admitted, even inside an ad break', () {
    for (final text in [
      _marked.replaceFirst('ad1.ts', 'https://127.0.0.1/secret.ts'),
      _marked.replaceFirst('DURATION=15', 'URI="https://evil.invalid/"'),
      _marked.replaceFirst('ad1.ts', '#EXT-X-NEW:URI="ghost"\nad1.ts'),
    ]) {
      expect(() => _screen(text), throwsA(isA<SourceFailure>()));
    }
  });

  test(
    'never edits partial, encrypted, mapped, ranged or mixed clocks',
    () async {
      final parsed = _screen(_marked);
      for (final tag in [
        '#EXT-X-KEY:METHOD=AES-128,URI="a"',
        '#EXT-X-MAP:URI="init.mp4"',
        '#EXT-X-PART:DURATION=1,URI="part"',
        '#EXT-X-BYTERANGE:128@0',
        '#EXT-X-START:TIME-OFFSET=1',
        '#EXT-X-GAP',
        '#EXT-X-DISCONTINUITY-SEQUENCE:2',
        '#EXT-X-PROGRAM-DATE-TIME:2026-01-02T12:00:01Z',
      ]) {
        final result = await reviewHls(
          parsed.replaceFirst('#EXTM3U', '#EXTM3U\n$tag'),
          allowEdits: true,
        );
        expect(result.replacement, isNull, reason: tag);
      }
      for (final text in [
        parsed.replaceAll('#EXT-X-ENDLIST', ''),
        parsed.replaceAll('#EXT-X-CUE-IN', ''),
        parsed.replaceAll('#EXT-X-CUE-OUT:15', '#EXT-X-CUE-OUT:30'),
        parsed.replaceAll(
          '#EXT-X-CUE-OUT:15',
          '#EXT-X-CUE-OUT:15\n#EXT-X-CUE-OUT:15',
        ),
      ]) {
        expect((await reviewHls(text, allowEdits: true)).timeline, isNull);
      }
      final disabled = await reviewHls(
        parsed,
        allowEdits: true,
        filterAds: false,
      );
      expect(disabled.replacement, isNull);
      expect(disabled.timeline!.cuts, isEmpty);
      expect(disabled.timeline!.sections.map((s) => s.kind), [
        SectionKind.opening,
        SectionKind.ending,
      ]);
      final offline = await reviewHls(parsed);
      expect(offline.replacement, isNull);
      final ad = offline.timeline!.sections.singleWhere(
        (s) => s.kind == SectionKind.ad,
      );
      expect(ad.start.inMilliseconds, 12500);
      expect(ad.end.inMilliseconds, 27500);
    },
  );

  test(
    'only a short independent insert with continuous surrounding PTS is removed',
    () async {
      var calls = 0;
      Future<HlsReview> inspect(
        int? spot,
        int? after, {
        String body = _show,
        bool enabled = true,
      }) => reviewHls(
        _screen(body),
        allowEdits: true,
        filterAds: enabled,
        probe: (name) async {
          calls++;
          final seconds = switch (name) {
            'scene.ts' => 1,
            'spot.ts' => spot,
            _ => after,
          };
          return seconds == null ? null : Duration(seconds: seconds);
        },
      );
      final clean = await inspect(1, 21);
      expect(calls, 3);
      expect(clean.timeline!.cuts, [const Duration(seconds: 20)]);
      expect(clean.replacement, isNot(contains('spot.ts')));
      expect((await inspect(21, 26)).replacement, isNull);
      expect((await inspect(1, 1)).replacement, isNull);
      expect((await inspect(1, null)).replacement, isNull);
      expect((await inspect(null, 21)).replacement, isNull);
      expect((await inspect(1, 25)).replacement, isNull);
      expect(
        (await inspect(
          1,
          21,
          body: _show.replaceFirst(':5,', ':90,'),
        )).replacement,
        isNull,
      );
      final before = calls;
      expect((await inspect(1, 21, enabled: false)).replacement, isNull);
      expect(calls, before);
      final broken = await reviewHls(
        _show,
        allowEdits: true,
        probe: (_) async => throw StateError('unavailable'),
      );
      expect(broken.replacement, isNull);
    },
  );

  test(
    'program dates translate labelled ranges without losing fractional seconds',
    () async {
      const body = '''#EXTM3U
#EXT-X-PROGRAM-DATE-TIME:2026-01-01T00:00:00Z
#EXT-X-DATERANGE:ID="a",CLASS="intro",START-DATE="2026-01-01T00:00:20.250Z",DURATION=90
#EXT-X-DATERANGE:ID="b",CLASS="ad",START-DATE="2026-01-01T00:10:00Z",END-DATE="2026-01-01T00:10:15Z"
#EXTINF:1400,
all.ts
#EXT-X-ENDLIST
''';
      final result = await reviewHls(_screen(body), allowEdits: true);
      expect(result.replacement, isNull);
      expect(
        result.timeline!.sections.map(
          (s) => (s.kind, s.start.inMilliseconds, s.end.inMilliseconds),
        ),
        [
          (SectionKind.opening, 20250, 110250),
          (SectionKind.ad, 600000, 615000),
        ],
      );
      expect(
        (await reviewHls(
          body.replaceFirst(
            '#EXTINF:',
            '#EXT-X-PROGRAM-DATE-TIME:2026-01-01T00:03:00Z\n#EXTINF:',
          ),
        )).timeline,
        isNull,
      );
    },
  );
}
