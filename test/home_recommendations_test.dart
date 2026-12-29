import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:shiori/data/bangumi/bangumi_models.dart';
import 'package:shiori/data/bangumi_bridge.dart';
import 'package:shiori/models/anime_models.dart';
import 'package:shiori/services/home_recommendations.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/state/home_selection.dart';

import 'support/home_fixture.dart';

HomeCandidate _item(
  int i, {
  String? title,
  String tag = '',
  double trend = 0,
}) => HomeCandidate(
  homeCard(i, title: title, genres: [tag]),
  trend: trend,
);

List<String> _ids(Iterable<HomeCandidate> items) =>
    items.map((e) => e.id).toList();

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('rating is bounded and shrinks early votes', () {
    expect(HomeCandidate.rating(double.nan, 3), .5);
    expect(HomeCandidate.rating(0, 100), .5);
    expect(HomeCandidate.rating(10, 0), closeTo(.5, .0001));
    expect(
      HomeCandidate.rating(9.8, 1),
      lessThan(HomeCandidate.rating(8, 1000)),
    );
    expect(HomeCandidate.rating(10, 500000), 1);
    expect(HomeCandidate.rating(2, 1000), 0);
  });

  test(
    'local history distinguishes previews, returning viewers and real watch time',
    () {
      final source = homeCard(
        1,
        genres: ['Action', '战斗', 'TV', '2026', 'Japan'],
      );
      final pick = _item(2, tag: '动作');
      expect(HomeCandidate(source).topics, {'战斗'});
      final preview = HomeTaste()..history(homeHistory(source, seconds: 5));
      expect(preview.known(HomeCandidate(source)), isTrue);
      expect(preview.affinity(pick), 0);
      final first = HomeTaste()..history(homeHistory(source, seconds: 90));
      final resumed = HomeTaste()
        ..history(homeHistory(source, seconds: 0, position: 200));
      final episodes = HomeTaste()
        ..history(homeHistory(source, seconds: 0, episodes: {1, 2, 3}));
      expect(first.affinity(pick), greaterThan(0));
      expect(resumed.affinity(pick), first.affinity(pick));
      expect(episodes.affinity(pick), greaterThan(first.affinity(pick)));
      expect(episodes.affinity(_item(3, tag: 'Romance')), 0);
    },
  );

  test('signals remain useful on English cards without AniList metadata', () {
    final taste = HomeTaste(
      preferDub: true,
    )..history(homeHistory(homeCard(1, title: 'Starlight Detective Season 1')));
    expect(
      taste.affinity(_item(2, title: 'Starlight Detective 2nd Season')),
      greaterThan(taste.affinity(_item(3, title: 'Forest Detective'))),
    );
    expect(taste.affinity(_item(3, title: 'Forest Detective')), greaterThan(0));
    expect(taste.affinity(_item(4, title: 'Unrelated Season 2')), 0);
    expect(taste.affinity(HomeCandidate(homeCard(5, dub: 3))), greaterThan(0));
  });

  test(
    'collection status, ratings and the adult and non-anime filters affect the profile',
    () {
      final taste = HomeTaste()
        ..collection(
          BangumiEntry(subject: homeSubject(1, tags: ['喜剧']), rate: 9),
        )
        ..collection(
          BangumiEntry(
            subject: homeSubject(2, tags: ['恐怖']),
            status: BangumiStatus.dropped,
          ),
        )
        ..collection(
          BangumiEntry(subject: homeSubject(3, tags: ['恋爱']), rate: 2),
        )
        ..collection(
          BangumiEntry(subject: homeSubject(4, tags: ['音乐'], type: 1)),
        )
        ..collection(
          BangumiEntry(subject: homeSubject(5, tags: ['运动'], nsfw: true)),
        );
      expect(taste.affinity(_item(6, tag: 'Comedy')), greaterThan(0));
      expect(taste.affinity(_item(7, tag: 'Horror')), lessThan(0));
      expect(taste.affinity(_item(8, tag: 'Romance')), lessThan(0));
      expect(taste.affinity(_item(9, tag: 'Music')), 0);
      expect(taste.affinity(_item(10, tag: 'Sports')), 0);
      expect(taste.known(_item(15, title: 'SERIES 2')), isTrue);
    },
  );

  test(
    'ranker masks duplicates, seen titles, recently served cards and repeated series',
    () {
      final entries = [
        _item(1, title: 'Daybreak', trend: 1),
        _item(2, title: 'Daybreak Season 2', trend: .95),
        _item(3, title: 'Nightfall', trend: .5),
        _item(3, title: 'Duplicate', trend: 1),
        _item(4),
        _item(5),
        _item(6),
      ];
      final taste = HomeTaste()..history(homeHistory(homeCard(6)));
      for (var i = 0; i < 30; i++) {
        final ids = _ids(
          pickHomeBatch(
            entries,
            taste,
            Random(i),
            limit: 8,
            recent: {'show-4'},
            exclude: {'show-5'},
          ),
        );
        expect(ids.toSet(), {'show-1', 'show-2', 'show-3', 'show-4'});
        expect(ids, hasLength(4));
        expect(ids.take(2), contains('show-3'));
        expect(ids.last, 'show-4');
      }
      expect(pickHomeBatch([], taste, Random(0), limit: 10), isEmpty);
    },
  );

  test('a novel title can surface inside a row of high-affinity series', () {
    final taste = HomeTaste()
      ..record(id: 'elsewhere', titles: [], labels: ['喜剧'], weight: 4);
    final pool = [
      for (var i = 1; i <= 14; i++) _item(i, tag: 'Comedy', trend: .65),
      _item(100, tag: 'Sports', trend: .4),
    ];
    for (var i = 0; i < 30; i++) {
      final batch = pickHomeBatch(pool, taste, Random(i), limit: 5);
      expect(batch.first.topics, contains('喜剧'));
      expect(batch.last.topics, contains('运动'));
    }
  });

  test(
    'recommendations sample different results and reproduce a particular seed',
    () {
      final rows = List.generate(50, _item);
      List<String> run(int seed) =>
          _ids(pickHomeBatch(rows, HomeTaste(), Random(seed), limit: 12));
      expect(run(4), run(4));
      expect(
        {for (int i = 0; i < 20; i++) run(i).first}.length,
        greaterThan(5),
      );
      final small = rows.take(2);
      expect(
        pickHomeBatch(
          small,
          HomeTaste(),
          Random(1),
          limit: 2,
          previousFirst: rows.first.id,
        ).first,
        rows[1],
      );
    },
  );

  test(
    'a mainland guest sees new seasonal titles across the banner, tray and feed',
    () async {
      final api = HomeBangumi();
      final session = HomeSession(
        client: api,
        rows: [BangumiEntry(subject: homeSubject(1), isPrivate: true)],
      );
      final app = AppController(bangumi: session, catalogCache: HomeCache());
      addTearDown(app.dispose);
      final shows = List.generate(100, (i) => homeSubject(i + 1));
      api.rows = [
        ...shows,
        shows.first,
        homeSubject(201, locked: true),
        homeSubject(202, nsfw: true),
        homeSubject(203, type: 3),
      ];
      api.chart = [
        shows[0],
        shows[1],
        shows[1],
        homeSubject(302, date: '2026-09-30'),
      ];
      await app.catalog.refresh();
      app.seedForTest(
        bookmarks: [shows[1].toCard()],
        progress: [homeHistory(shows[2].toCard(), mode: ViewingMode.mainland)],
      );
      final random = Random(42);
      HomeSelection build() =>
          HomeSelection(app, ViewingMode.mainland, homeDay, random);
      final list = build()..start();
      expect(list.seasonalBanner, isTrue);
      expect(list.watching, isTrue);
      expect(list.spotlight, hasLength(5));
      expect(list.season, hasLength(14));
      expect(list.trending, hasLength(3));
      expect(list.updates, hasLength(100));
      final first = _ids(list.picks);
      expect(first, hasLength(12));
      list.append();
      expect(_ids(list.picks).take(12), first);
      final shown = [...list.spotlight, ...list.season, ...list.picks];
      expect(_ids(shown).toSet(), hasLength(43));
      expect(
        shown.every(
          (e) =>
              e.subject!.id > 3 &&
              (e.subject!.id <= 100 || e.subject!.id == 302),
        ),
        isTrue,
      );
      expect(list.spotlight.every((e) => e.seasonal), isTrue);
      final next = build()
        ..preserve(list)
        ..start(shuffle: true);
      final nextIds = _ids([
        ...next.spotlight,
        ...next.season,
        ...next.picks,
      ]).toSet();
      expect(
        nextIds.intersection({
          ...first,
          ..._ids(list.spotlight),
          ..._ids(list.season.take(5)),
        }),
        isEmpty,
      );
      final third = build()
        ..preserve(next)
        ..start(shuffle: true);
      expect(_ids(third.picks).toSet().intersection(first.toSet()), isEmpty);
      final frozen = build()..preserve(list);
      expect(_ids(frozen.picks), _ids(list.picks));
      while (frozen.canAppend) {
        frozen.append();
      }
      final all = [...frozen.spotlight, ...frozen.season, ...frozen.picks];
      expect(_ids(all).toSet(), hasLength(all.length));
      expect(all, hasLength(98));
    },
  );

  test(
    'signed Bangumi ignores private records and personalizes from public collection',
    () {
      final session = HomeSession(
        signed: true,
        rows: [
          BangumiEntry(subject: homeSubject(1, tags: ['喜剧']), rate: 9),
          BangumiEntry(subject: homeSubject(2, tags: ['恋爱']), isPrivate: true),
          BangumiEntry(
            subject: homeSubject(3, tags: ['悬疑']),
            status: BangumiStatus.dropped,
          ),
        ],
      );
      final app = AppController(bangumi: session);
      addTearDown(app.dispose);
      app.catalog.trending = List.generate(
        24,
        (i) => homeSubject(
          i + 1,
          tags: [if (i == 1) '恋爱' else if (i < 10) '喜剧' else '悬疑'],
        ),
      );
      for (var seed = 0; seed < 10; seed++) {
        final list = HomeSelection(
          app,
          ViewingMode.mainland,
          homeDay,
          Random(seed),
        )..start();
        expect(list.spotlight.first.topics, contains('喜剧'));
        while (list.canAppend) {
          list.append();
        }
        final ids = _ids([...list.spotlight, ...list.season, ...list.picks]);
        expect(ids, isNot(contains(bangumiSlug(1))));
        expect(ids, isNot(contains(bangumiSlug(3))));
        expect(ids, contains(bangumiSlug(2)));
      }
    },
  );

  test('only matching anime bookmarks count towards the title sample', () {
    final app = AppController();
    addTearDown(app.dispose);
    final older = homeCard(3);
    app.seedForTest(
      feed: HomeFeed(
        featured: [
          homeCard(1, title: 'Saved'),
          homeCard(2),
          older,
        ],
        fresh: const [],
        topWeek: const [],
        topAll: const [],
      ),
      bookmarks: [
        for (var i = 0; i < 80; i++)
          homeSubject(100 + i, type: i.isEven ? 1 : 2).toCard(),
        homeCard(4, title: 'Saved'),
        for (var i = 0; i < 79; i++) homeCard(200 + i),
        older,
      ],
    );
    final list = HomeSelection(app, ViewingMode.english, homeDay, Random(1))
      ..start();
    expect(_ids(list.spotlight), ['show-2']);
  });

  test('private records cannot displace the public Bangumi title sample', () {
    final session = HomeSession(
      signed: true,
      rows: [
        for (var i = 0; i < 128; i++)
          BangumiEntry(subject: homeSubject(100 + i), isPrivate: true),
        BangumiEntry(subject: homeSubject(3, locked: true)),
        BangumiEntry(subject: homeSubject(4, nsfw: true)),
        BangumiEntry(subject: homeSubject(5, title: 'Tracked')),
        for (var i = 0; i < 127; i++)
          BangumiEntry(subject: homeSubject(300 + i)),
        BangumiEntry(subject: homeSubject(6)),
      ],
    );
    final app = AppController(bangumi: session);
    addTearDown(app.dispose);
    app.catalog.trending = [
      homeSubject(1, title: 'Tracked'),
      homeSubject(2),
      // The catalog can have older flags than the signed-in collection.
      homeSubject(3), homeSubject(4), homeSubject(6),
    ];
    final list = HomeSelection(app, ViewingMode.mainland, homeDay, Random(1))
      ..start();
    expect(_ids([...list.spotlight, ...list.season, ...list.picks]), [
      bangumiSlug(2),
    ]);
  });

  test(
    'new progress and bookmark tags survive local JSON, older saves still load',
    () {
      final card = homeCard(5, genres: ['Romance', 'Drama']);
      final history = homeHistory(card);
      expect(AnimeCardItem.fromJson(card.toJson()).genres, card.genres);
      expect(WatchProgress.fromJson(history.toJson()).genres, card.genres);
      expect(history.copyWith(positionSeconds: 60).genres, card.genres);
      expect(
        WatchProgress.fromJson(history.toJson()..remove('genres')).genres,
        isEmpty,
      );
      expect(
        AnimeCardItem.fromJson(
          card.toJson()..['genres'] = [2, '', null, 'Comedy'],
        ).genres,
        ['Comedy'],
      );
    },
  );
}
