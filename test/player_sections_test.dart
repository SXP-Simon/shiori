import 'dart:async';

import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shiori/data/ani_skip.dart';
import 'package:shiori/data/storage/local_shelf_store.dart';
import 'package:shiori/data/title_index.dart';
import 'package:shiori/models/playback_sections.dart';
import 'package:shiori/services/player/episode_sections.dart';
import 'package:shiori/services/player/section_session.dart';
import 'package:shiori/services/player/section_skip.dart';

Duration _s(num seconds) => Duration(milliseconds: (seconds * 1000).round());
final _op = (
  kind: SectionKind.opening,
  start: _s(43.87),
  end: _s(133.87),
  source: SectionSource.chapter,
);
final _ed = (
  kind: SectionKind.ending,
  start: _s(1380),
  end: _s(1470),
  source: SectionSource.chapter,
);
const _auto = SkipSettings(songs: SkipMode.automatic);

void main() {
  test('one saved OP/ED preference, independently validated fields', () async {
    expect(SkipSettings.fromJson({}).songs, SkipMode.prompt);
    final bad = SkipSettings.fromJson({
      'songs': 'autoplay',
      'community': 1,
      'forwardSeconds': 9000,
    });
    expect(bad.songs, SkipMode.prompt);
    expect(bad.community, isFalse);
    expect(bad.forwardSeconds, 85);
    SharedPreferences.setMockInitialValues({'shiori_skip_settings_v1': '{'});
    final store = LocalShelfStore();
    await store.init();
    expect(store.loadSkipSettings().songs, SkipMode.prompt);
    final prefs = _auto.copyWith(
      community: true,
      filterAds: false,
      forwardSeconds: 93,
    );
    expect(await store.saveSkipSettings(prefs), isTrue);
    final restored = LocalShelfStore();
    await restored.init();
    final saved = restored.loadSkipSettings();
    expect(saved.toJson(), prefs.toJson());
    expect(saved.mode(SectionKind.opening), SkipMode.automatic);
    expect(saved.mode(SectionKind.ending), SkipMode.automatic);
    expect(saved.mode(SectionKind.ad), SkipMode.off);
  });

  test('cold opens, stingers and a last named ED keep exact endpoints', () {
    final chapters = [
      (time: _s(0), title: 'Cold open'),
      (time: _op.start, title: 'OP: Theme'),
      (time: _op.end, title: 'Episode'),
      (time: _ed.start, title: 'エンディング'),
    ];
    expect(chapterSections(chapters, _ed.end), [_op, _ed]);
    expect(
      chapterSections([
        ...chapters,
        (time: _ed.end, title: 'Post-credits'),
      ], _s(1550)),
      [_op, _ed],
    );
    expect(chapterSections(chapters.reversed.toList(), _ed.end), isEmpty);
    for (final text in ['Opening theme', '片头曲', 'OP 2', 'オープニング', '片頭']) {
      expect(sectionLabel(text), SectionKind.opening);
    }
    for (final text in ['ED', 'Ending Credits', '片尾曲', 'ED - Song']) {
      expect(sectionLabel(text), SectionKind.ending);
    }
    for (final text in [
      'End of battle',
      'After ED',
      'Operation',
      'Opening act',
      'EDit',
    ]) {
      expect(sectionLabel(text), isNull);
    }
  });

  test('only unnamed plausible chapters near the edges give estimates', () {
    final chapters = [
      (time: _s(0), title: 'Chapter 01'),
      (time: _s(90), title: 'Scene'),
      (time: _s(610), title: ''),
      (time: _s(700), title: ''),
      (time: _s(1360), title: 'After the storm'),
      (time: _s(1450), title: 'Preview'),
    ];
    final sections = chapterSections(chapters, _s(1500));
    expect(sections.single.source, SectionSource.estimate);
    expect(sections.single.kind, SectionKind.opening);
    expect(chapterSections([(time: _s(0), title: '')], _s(90)), isEmpty);
  });

  test('explicit source intervals require both numeric endpoints', () {
    expect(
      sourceSections({
        'start': 85,
        'countdown': 15,
        'intro': {'start': '5', 'end': 95},
        'ed': {'start': 1380},
        'op': {'start': 500, 'end': 495},
      }),
      isEmpty,
    );
    final sections = sourceSections({
      'intro': {'start': 43.87, 'end': 133.87},
      'outro': {'startTime': 1380, 'endTime': 1470},
    });
    expect(sections.map((s) => (s.kind, s.start, s.end)), [
      (_op.kind, _op.start, _op.end),
      (_ed.kind, _ed.start, _ed.end),
    ]);
  });

  test('AniSkip matches each cut independently and never scales the clock', () {
    Map<String, Object> row(String type, num length, num start, num end) => {
      'episodeLength': length,
      'skipType': type,
      'interval': {'startTime': start, 'endTime': end},
    };
    final raw = {
      'found': true,
      'results': [
        row('op', 1469.9, 43.87, 133.87),
        row('ed', 1470.1013, 1378.647, 1470),
        row('op', 1559.949, 3.221, 93.221),
        row('op', 1470, 1430, 1460),
        row('ed', 1470, -1, 1460),
        row('op', 1470, 30, double.nan),
        row('op', 1470, 0, 1000),
        row('recap', 1470, 0, 60),
      ],
    };
    final short = parseAniSkip(raw, _s(1470));
    expect(short.map((s) => s.start), [_s(43.87), _s(1378.647)]);
    expect(parseAniSkip(raw, _s(1469.8)).last.end, _s(1469.8));
    expect(parseAniSkip(raw, _s(1560.867)).single.start, _s(3.221));
    expect(parseAniSkip(raw, _s(1490)), isEmpty);
    expect(
      parseAniSkip({'found': false, 'results': raw['results']}, _s(1470)),
      isEmpty,
    );
  });

  group('playback clock', () {
    late SectionSkip skip;
    Duration? tick(
      num position, {
      num? wall,
      bool visible = true,
      bool playing = true,
      double speed = 1,
    }) => skip.sample(
      now: _s(wall ?? position),
      position: _s(position),
      visible: visible,
      playing: playing,
      rate: speed,
    );
    setUp(() {
      skip = SectionSkip()
        ..configure(duration: _s(1470), settings: _auto, sections: [_op, _ed]);
    });
    tearDown(() => skip.dispose());

    void skipEnding() {
      for (int i = 1375; i < 1380; i++) {
        expect(tick(i), isNull);
      }
      expect(tick(1380), _ed.end);
      expect(skip.value!.kind, SectionKind.ending);
      expect(skip.terminalOrigin(_ed.end), _s(1380));
    }

    test('five visible seconds before an exact jump, undo will not loop', () {
      for (int i = 0; i < 10; i++) {
        expect(tick(39 + i * .5), isNull);
        expect(skip.value!.notice, SkipNotice.countdown);
      }
      expect(tick(44), _op.end);
      expect(skip.value!.notice, SkipNotice.undo);
      expect(tick(134, wall: 44.1), isNull);
      expect(skip.activate(_s(134)), _s(44));
      for (int i = 0; i < 12; i++) {
        expect(tick(44 + i, wall: 45 + i), isNull);
        expect(skip.value, isNull);
      }
    });

    test('the same mode includes an ED ending at EOF', () {
      skipEnding();
      expect(skip.terminalOrigin(_s(1471)), isNull);
      skip.manualSeek();
      expect(skip.terminalOrigin(_ed.end), isNull);
    });

    test('hiding the prompt keeps the true position until a reset', () {
      skipEnding();
      tick(1380, visible: false);
      expect(skip.value, isNull);
      expect(skip.terminalOrigin(_ed.end), _s(1380));
      skip.reset();
      expect(skip.terminalOrigin(_ed.end), isNull);
    });

    test('undoing a terminal jump releases the tracking position', () {
      skipEnding();
      expect(skip.activate(_ed.end), _s(1380));
      expect(skip.terminalOrigin(_ed.end), isNull);
    });

    test('a failed skip cannot block normal tracking', () {
      skipEnding();
      skip.seekFailed();
      expect(skip.terminalOrigin(_ed.end), isNull);
    });

    test('a replay of the same file releases the pre-skip position', () {
      skipEnding();
      tick(1470);
      tick(0, wall: 1471);
      expect(skip.terminalOrigin(_ed.end), isNull);
      expect(skip.value, isNull);
    });

    test('late source refinements cannot rearm a cancelled song', () {
      tick(39);
      skip.dismiss();
      skip.configure(
        duration: _s(1470),
        settings: _auto,
        sections: [
          (
            kind: _op.kind,
            start: _s(44),
            end: _s(134),
            source: SectionSource.site,
          ),
          _ed,
        ],
      );
      for (int i = 40; i < 54; i++) {
        expect(tick(i), isNull);
        expect(skip.value, isNull);
      }
    });

    test('a site ED stops at credits and preserves the final scene', () {
      final site = sourceSections({
        'outro': {'start': 1375, 'end': 1438},
      });
      skip.configure(
        duration: _s(1464.083),
        settings: _auto,
        sections: [
          ...site,
          (
            kind: _ed.kind,
            start: _s(1372),
            end: _s(1464),
            source: SectionSource.community,
          ),
        ],
      );
      for (int i = 1370; i < 1375; i++) {
        expect(tick(i), isNull);
      }
      expect(tick(1375), _s(1438));
      expect(skip.terminalOrigin(_s(1464.083)), isNull);
    });

    test(
      'cancel, pause, stalling, seek and a hidden route never force a seek',
      () {
        tick(39);
        tick(40);
        skip.pause();
        tick(40, wall: 80, playing: false);
        expect(tick(41, wall: 81), isNull);
        expect(skip.value!.seconds, 4);
        expect(tick(42, wall: 82), isNull);
        skip.dismiss();
        expect(tick(44, wall: 84), isNull);
        expect(skip.value, isNull);
        tick(1376, wall: 85);
        tick(1378, wall: 86, visible: false);
        expect(tick(1380, wall: 88), isNull);
        expect(skip.value!.notice, SkipNotice.offer);
        skip.manualSeek();
        expect(tick(1400, wall: 89), isNull);
        expect(skip.value!.notice, SkipNotice.offer);
      },
    );

    test(
      'resume inside the OP is manual, fades, then is available with controls',
      () {
        for (int i = 0; i < 10; i++) {
          expect(tick(57 + i), isNull);
          expect(skip.value!.notice, SkipNotice.offer);
          expect(skip.value!.controlsOnly, i >= 5);
        }
        expect(skip.activate(_s(66)), _op.end);
        expect(skip.activate(_op.end), _s(66));
      },
    );

    test('at 2x there are still five full seconds to cancel', () {
      for (int i = 0; i < 5; i++) {
        expect(tick(34 + 2 * i, wall: i, speed: 2), isNull);
      }
      expect(tick(44, wall: 5, speed: 2), _op.end);
    });

    test('a jump from the seek bar cannot satisfy a countdown', () {
      tick(39);
      tick(40);
      skip.manualSeek();
      for (int i = 0; i < 10; i++) {
        expect(tick(44 + i, wall: 41 + i), isNull);
      }
      expect(skip.value!.notice, SkipNotice.offer);
      skip.seekFailed();
      expect(skip.value, isNull);
    });

    test(
      'ambiguous chapters and conflicting ranges never authorize a jump',
      () {
        skip.configure(
          duration: _s(1470),
          settings: _auto,
          sections: [
            _op,
            (kind: _op.kind, start: _s(50), end: _s(130), source: _op.source),
          ],
        );
        tick(60);
        expect(skip.value, isNull);
        skip.configure(
          duration: _s(1470),
          settings: _auto,
          sections: [
            (
              kind: _op.kind,
              start: _s(60),
              end: _s(150),
              source: SectionSource.estimate,
            ),
          ],
        );
        tick(60);
        expect(skip.value!.notice, SkipNotice.offer);
        skip.configure(
          duration: _s(1470),
          settings: const SkipSettings(songs: SkipMode.off),
          sections: [_op],
        );
        expect(skip.value, isNull);
      },
    );

    testWidgets(
      'a filtered splice is acknowledged only once, nudges expire paused',
      (t) async {
        skip.configure(
          duration: _s(1470),
          settings: _auto,
          sections: [],
          cuts: [_s(90)],
        );
        tick(89);
        tick(90);
        expect(skip.value!.notice, SkipNotice.filtered);
        expect(skip.activate(_s(90)), isNull);
        await t.pump(const Duration(seconds: 2));
        expect(skip.value, isNull);
        tick(89, wall: 91);
        tick(90, wall: 92);
        expect(skip.value, isNull);
        skip.manualSeek(forwardSeconds: 85);
        expect(skip.value!.seconds, 85);
        await t.pump(const Duration(seconds: 2));
        expect(skip.value, isNull);
      },
    );
  });

  test(
    'lookup requires opt-in, online playback and an exact ID, ignores late data',
    () async {
      final skip = SectionSkip();
      addTearDown(skip.dispose);
      final requests = <(int, int, Duration, CancelToken)>[];
      final pending = Completer<List<PlaybackSection>>();
      final session = SectionSession(skip, (id, ep, length, token) {
        requests.add((id, ep, length, token));
        return pending.future;
      });
      final index = TitleIndex(
        load: () async => '400602\t154587\t52991\t20230929\tTV\t\t\t\tTitle',
      );
      void configure({bool online = true, bool enabled = true}) =>
          session.update(
            settings: _auto.copyWith(community: enabled),
            duration: _s(1470),
            player: null,
            index: index,
            episode: 1,
            mal: null,
            bangumi: 400602,
            aniList: null,
            local: !online,
          );
      configure(enabled: false);
      configure(online: false);
      expect(requests, isEmpty);
      configure();
      configure();
      await pumpEventQueue();
      expect(requests.single.$1, 52991);
      expect(requests.single.$2, 1);
      expect(requests.single.$3, _s(1470));
      session.close();
      expect(requests.single.$4.isCancelled, isTrue);
      pending.complete([_op]);
      await pumpEventQueue();
      skip.sample(
        now: _s(44),
        position: _s(44),
        visible: true,
        playing: true,
        rate: 1,
      );
      expect(skip.value, isNull);
    },
  );
}
