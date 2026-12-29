import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shiori/data/anilist/anilist_models.dart';
import 'package:shiori/data/bangumi/bangumi_models.dart';
import 'package:shiori/data/storage/local_shelf_store.dart';
import 'package:shiori/models/anime_models.dart';
import 'package:shiori/models/schedule_period.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/state/home_catalog.dart';
import 'package:shiori/state/home_selection.dart';

import 'support/anilist_fixture.dart';
import 'support/home_fixture.dart';

class _SignedStore extends LocalShelfStore {
  @override
  String loadAniListToken() => 'viewer-mock';

  @override
  AniListUser loadAniListUser() => const AniListUser(id: 51, name: 'fixture');
}

AniListJson _media(int id, {String? title}) => {
  'id': id,
  'type': 'ANIME',
  'isAdult': false,
  'seasonYear': 2026,
  'format': 'TV',
  'averageScore': 80,
  'genres': ['Comedy'],
  'title': {'english': title ?? 'Show $id'},
  'coverImage': {'large': 'https://example.org/cover$id.jpg'},
  'bannerImage': 'https://example.org/art$id.jpg',
};

AniListJson _metadata(int id) => {
  'season': {
    'media': [_media(id)],
  },
  'recent': {
    'mediaList': [
      {
        'id': 3,
        'mediaId': 6,
        'private': false,
        'status': 'COMPLETED',
        'score': 9,
        'media': _media(6, title: 'Show 6'),
      },
    ],
  },
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late LocalShelfStore store;
  late HomeSource source;
  late HomeBangumi bangumi;
  late AniListFixture api;
  late HomeCatalog catalog;
  HomeCatalog build() {
    final c = HomeCatalog(store, source, bangumi, api.client);
    addTearDown(c.dispose);
    return c;
  }

  Future<void> english({int? viewer, String? token, bool useBangumi = false}) =>
      catalog.load(
        date: homeDay,
        mode: ViewingMode.english,
        useBangumi: useBangumi,
        viewer: viewer,
        token: token,
      );
  Future<void> mainland([DateTime? day]) => catalog.load(
    date: day ?? homeDay,
    mode: ViewingMode.mainland,
    useBangumi: true,
  );

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    store = LocalShelfStore();
    await store.init();
    source = HomeSource();
    bangumi = HomeBangumi();
    api = AniListFixture();
    catalog = build();
  });

  test('whitespace-only titles cannot count as a playable feed', () {
    final item = homeCard(99, title: '  ', jp: '　');
    expect(
      HomeFeed(
        featured: [item],
        fresh: [item],
        topWeek: [item],
        topAll: [item],
      ).isEmpty,
      isTrue,
    );
  });

  test('unusable home rows cannot replace the last playable feed', () async {
    final app = AppController(
      store: store,
      client: source,
      anilist: api.client,
    );
    addTearDown(app.dispose);
    final cached = source.feed;
    await app.refreshHome(includeSeason: false);

    final untitled = homeCard(7, title: '');
    source.feed = HomeFeed(
      featured: [untitled],
      fresh: const [],
      topWeek: [untitled],
      topAll: [],
    );
    await app.refreshHome(includeSeason: false);
    expect(app.homeFeed, same(cached));
    expect(app.homeError, isNotNull);
    expect(store.loadCachedHome()!.fresh.first.slug, cached.fresh.first.slug);

    await store.saveCachedHome(source.feed);
    expect(store.loadCachedHome(), isNull);

    // A single native title is enough, even without an episode count.
    source.feed.topAll.add(
      const AnimeCardItem(
        slug: 'show-7',
        infoUrl: '',
        enTitle: '',
        jpTitle: '夏の列車',
        posterUrl: '',
      ),
    );
    await app.refreshHome(includeSeason: false);
    expect(app.homeError, isNull);
    expect(store.loadCachedHome()!.topAll.single.jpTitle, '夏の列車');
  });

  test('only real animation premieres in this quarter qualify', () {
    final period = SchedulePeriod.current(homeDay);
    bool qualifies(String date) =>
        HomeCatalog.inSeason(homeSubject(1, date: date), period);
    expect(qualifies('2026-10-01'), isTrue);
    expect(qualifies('2026-12-31'), isTrue);
    for (final date in [
      '2026-09-30',
      '2027-01-01',
      '2026-11-00',
      '2026-11-31',
      '2026-11',
      '2026-10-xx',
      '',
    ]) {
      expect(qualifies(date), isFalse, reason: date);
    }
    for (final bad in [
      homeSubject(1, type: 4),
      homeSubject(2, locked: true),
      homeSubject(3, nsfw: true),
      homeSubject(0),
      homeSubject(4, title: ''),
    ]) {
      expect(HomeCatalog.inSeason(bad, period), isFalse);
    }
  });

  test(
    'season requests are coalesced, bounded and cached without title searches',
    () async {
      final pending = bangumi.gate = Completer<BangumiPage<BangumiSubject>>();
      final f = mainland();
      expect(identical(f, mainland()), isTrue);
      expect(catalog.loading, isTrue);
      final request = bangumi.searches.single;
      expect(request.keyword, isEmpty);
      expect(request.sort, 'heat');
      expect(request.dates, ['>=2026-10-01', '<2027-01-01']);
      pending.complete(
        BangumiPage(
          items: [
            homeSubject(201, nsfw: true),
            homeSubject(202, date: '2026-07-01'),
            ...List.generate(30, (i) => homeSubject(i + 1)),
          ],
        ),
      );
      await f;
      expect(catalog.loading, isFalse);
      expect(catalog.bangumiSeason, hasLength(20));
      expect(catalog.bangumiSeason.first.id, 1);
      await mainland();
      expect(bangumi.searches, hasLength(1));
      expect(bangumi.pages, isEmpty);
      expect(source.requests, isEmpty);
      expect(api.calls, isEmpty);
      final restored = build();
      await restored.load(
        date: homeDay,
        mode: ViewingMode.mainland,
        useBangumi: true,
      );
      expect(
        restored.bangumiSeason.map((e) => e.id),
        catalog.bangumiSeason.map((e) => e.id),
      );
      expect(bangumi.searches, hasLength(1));
      expect(
        jsonEncode(store.cachedSeason(ViewingMode.mainland)),
        isNot(contains('summary')),
      );
    },
  );

  test(
    'expired same-season cache renders immediately and survives a failed refresh, never crosses quarters',
    () async {
      await store.saveSeason(ViewingMode.mainland, {
        'period': '2026-10-01',
        'updated': DateTime.now()
            .subtract(const Duration(hours: 7))
            .toIso8601String(),
        'cards': [homeSubject(11).toJson()],
      });
      bangumi.gate = Completer<BangumiPage<BangumiSubject>>();
      final task = mainland();
      expect(catalog.bangumiSeason.single.id, 11);
      bangumi.gate!.completeError(StateError('offline'));
      await task;
      expect(catalog.bangumiSeason.single.id, 11);
      bangumi.gate = null;
      await mainland(DateTime(2027, 1, 1));
      expect(catalog.bangumiSeason, isEmpty);
      expect(bangumi.searches.last.dates, ['>=2027-01-01', '<2027-04-01']);
    },
  );

  test(
    'late season and archive cannot leak into another mode or quarter',
    () async {
      final old = bangumi.gate = Completer<BangumiPage<BangumiSubject>>();
      final first = mainland();
      final oldArchive = bangumi.next =
          Completer<BangumiPage<BangumiSubject>>();
      final more = catalog.more();
      await english(useBangumi: true);
      old.complete(BangumiPage(items: bangumi.rows));
      oldArchive.complete(BangumiPage(items: bangumi.archive));
      await Future.wait([first, more]);
      expect(catalog.englishSeason, hasLength(24));
      expect(catalog.bangumiSeason, isEmpty);
      expect(catalog.bangumiArchive, isEmpty);
      expect(catalog.loadingMore, isFalse);
      expect(store.cachedSeason(ViewingMode.mainland), isNull);
      expect(api.calls, isEmpty);
    },
  );

  test(
    'source posters can render before slow AniList, only public source cards persist',
    () async {
      final pending = Completer<AniListJson>();
      api.respond = (_, _) => pending.future;
      final task = english(viewer: 51, token: 'signed-mock');
      await pumpEventQueue();
      expect(catalog.loading, isTrue);
      expect(catalog.englishSeason, hasLength(24));
      final req = source.requests.single;
      expect(
        (req.year, req.season, req.sort, req.query, req.genres.isEmpty),
        ('2026', 'FALL', 'popularity', '', true),
      );
      expect(catalog.metadata, isEmpty);
      pending.complete(_metadata(1));
      await task;
      expect(catalog.metadata.single.id, 1);
      expect(catalog.recent.single.id, 6);
      final json = jsonEncode(store.cachedSeason(ViewingMode.english));
      for (final marker in [
        'signed-mock',
        'viewer',
        'mediaListEntry',
        'example.org',
        'recent',
        'private',
      ]) {
        expect(json, isNot(contains(marker)));
      }
      await english(viewer: 51, token: 'signed-mock');
      expect(api.calls, hasLength(1));
      expect(source.requests, hasLength(1));
      await english(useBangumi: true, viewer: 51, token: 'signed-mock');
      expect(api.calls, hasLength(1));
      expect(catalog.metadata, isEmpty);
      expect(catalog.recent, isEmpty);
      expect(catalog.englishSeason, hasLength(24));
    },
  );

  test(
    'signing out while the request is pending discards the previous account response',
    () async {
      final pending = Completer<AniListJson>();
      api.respond = (_, vars) =>
          vars['signed'] == true ? pending.future : _metadata(22);
      final signed = english(viewer: 1, token: 'mock');
      await pumpEventQueue();
      await english();
      expect(catalog.metadata.single.id, 22);
      expect(catalog.recent, isEmpty);
      pending.complete(_metadata(10));
      await signed;
      expect(catalog.metadata.single.id, 22);
      expect(catalog.recent, isEmpty);
    },
  );

  test(
    'API throttling never discards a playable season or starts a retry loop',
    () async {
      api.status = 403;
      await english();
      expect(catalog.englishSeason, hasLength(24));
      expect(catalog.metadata, isEmpty);
      await english();
      expect(api.calls, hasLength(1));
      expect(source.requests, hasLength(1));
    },
  );

  test(
    'on-demand pages avoid duplicate calls and retry exactly the failed page',
    () async {
      await mainland();
      final wait = bangumi.next = Completer<BangumiPage<BangumiSubject>>();
      final loading = catalog.more();
      await catalog.more();
      expect(bangumi.pages, hasLength(1));
      expect(catalog.loadingMore, isTrue);
      wait.completeError(StateError('temporary'));
      await loading;
      expect(catalog.failedMore, isTrue);
      expect(catalog.loadingMore, isFalse);
      bangumi.next = null;
      await catalog.more();
      expect(catalog.failedMore, isFalse);
      expect(bangumi.pages[1], bangumi.pages.first);
      expect(catalog.bangumiArchive, hasLength(24));
      while (catalog.hasMore) {
        await catalog.more();
      }
      expect(bangumi.pages.toSet(), hasLength(40));
      expect(
        bangumi.pages.every((n) => n >= 0 && n < 1000 && n % 24 == 0),
        isTrue,
      );
      await catalog.more();
      expect(bangumi.pages, hasLength(41));
    },
  );

  test(
    'AniList can supply the season on its own without generating a watch URL',
    () async {
      final wait = source.gate = Completer<List<AnimeCardItem>>();
      api.respond = (_, _) => _metadata(1);
      final app = AppController(
        store: store,
        client: source,
        anilist: api.client,
      );
      addTearDown(app.dispose);
      final task = app.loadSeason(day: homeDay);
      await pumpEventQueue();
      final initial = HomeSelection(
        app,
        ViewingMode.english,
        homeDay,
        Random(1),
      )..start();
      expect(initial.spotlight.single.aniList?.id, 1);
      expect(initial.spotlight.single.card.directWatchUrl, isEmpty);
      wait.completeError(StateError('source unavailable'));
      await task;
      expect(app.homeCatalog.metadata.single.id, 1);
      expect(app.homeCatalog.englishSeason, isEmpty);
    },
  );

  test(
    'only unambiguous matches with compatible format and year inherit AniList signals',
    () async {
      api.respond = (_, _) => {
        'season': {
          'media': [
            _media(1),
            _media(2),
            _media(3),
            _media(4),
            _media(5),
            _media(50, title: 'Show 5'),
          ],
        },
      };
      source.rows = [
        homeCard(1, meta: 'TV · 2026'),
        homeCard(2, meta: 'TV · 2019'),
        homeCard(3, jp: 'An unrelated season'),
        homeCard(4, meta: 'Movie · 2026'),
        homeCard(5),
      ];
      final app = AppController(
        store: store,
        client: source,
        anilist: api.client,
      );
      addTearDown(app.dispose);
      await app.loadSeason(day: homeDay);
      final list = HomeSelection(app, ViewingMode.english, homeDay, Random(1))
        ..start();
      final cards = [...list.spotlight, ...list.season, ...list.picks];
      expect(cards, hasLength(5));
      final enriched = cards.where((e) => e.topics.contains('喜剧')).single;
      expect(enriched.card.slug, 'show-1');
      expect(enriched.banner, contains('art1.jpg'));
      expect(enriched.aniList, isNull);
      expect(enriched.card.infoUrl, source.rows.first.infoUrl);
    },
  );

  test(
    'an authorized viewer contributes only with sync enabled and only in AniList mode',
    () async {
      SharedPreferences.setMockInitialValues({
        'shiori_viewing_mode_v1': ['english', 'aniList'],
        'shiori_anilist_auto_sync_v1': false,
      });
      api.respond = (_, _) => _metadata(1);
      final app = AppController(
        store: _SignedStore(),
        client: source,
        anilist: api.client,
      );
      addTearDown(app.dispose);
      await app.bootstrap(fetchRemote: false);
      await app.loadSeason(day: homeDay);
      expect(api.variables['signed'], isFalse);
      expect(app.homeCatalog.recent, isEmpty);
      await app.setAniListAutoSync(true);
      await app.loadSeason(day: homeDay);
      expect(api.variables['viewer'], 51);
      expect(app.homeCatalog.recent.single.id, 6);
      final list = HomeSelection(app, ViewingMode.english, homeDay, Random(5))
        ..start();
      while (list.canAppend) {
        list.append();
      }
      expect(
        [...list.spotlight, ...list.season, ...list.picks].map((e) => e.id),
        isNot(contains('show-6')),
      );
      await app.setAniListAutoSync(false);
      expect(app.homeCatalog.recent, isEmpty);
      await app.loadSeason(day: homeDay);
      expect(api.variables['signed'], isFalse);
      await app.setViewingMode(
        ViewingMode.english,
        tracker: TrackingService.bangumi,
      );
      expect(app.homeCatalog.recent, isEmpty);
      expect(app.homeCatalog.metadata, isEmpty);
      expect(api.calls, hasLength(3));
    },
  );

  test(
    'a blank featured tile cannot hide a complete card for the same show',
    () async {
      source.feed = HomeFeed(
        featured: [
          homeCard(1, title: ''),
          homeCard(2, title: 'Featured'),
          homeCard(2, title: ''),
          homeCard(3, title: ''),
        ],
        fresh: [homeCard(1), homeCard(2)],
        topWeek: [homeCard(1)],
        topAll: const [],
      );
      final app = AppController(
        store: store,
        client: source,
        anilist: api.client,
      );
      addTearDown(app.dispose);
      await app.refreshHome(includeSeason: false);
      final list = HomeSelection(app, ViewingMode.english, homeDay, Random(1))
        ..start();
      expect(list.spotlight.map((e) => e.card.enTitle), ['Show 1', 'Featured']);
      expect(list.updates.map((e) => e.card.enTitle), ['Show 1', 'Featured']);
      expect(list.trending.single.card.enTitle, 'Show 1');
    },
  );

  test('latest release tracks survive a sparse featured tile', () async {
    const tile = AnimeCardItem(
      slug: 'show-1',
      enTitle: 'Spotlight',
      jpTitle: '',
      infoUrl: 'https://9anime.ms/info/show-1',
      posterUrl: '',
      dubCount: 4,
      directWatchUrl: 'https://9anime.ms/watch/show-1/1',
    );
    source.feed = HomeFeed(
      featured: [tile, homeCard(2)],
      fresh: [
        homeCard(2, title: '', dub: 7),
        homeCard(1, dub: 1),
        homeCard(2, dub: 2),
        homeCard(2, dub: 3),
        homeCard(2, dub: 1),
      ],
      topWeek: [homeCard(1)],
      topAll: const [],
    );
    final app = AppController(
      store: store,
      client: source,
      anilist: api.client,
    );
    addTearDown(app.dispose);
    await app.refreshHome(includeSeason: false);
    final list = HomeSelection(app, ViewingMode.english, homeDay, Random(1))
      ..start();
    expect(list.spotlight.first.card, same(tile));
    expect(list.trending.single.card, same(tile));
    expect(list.updates.map((r) => (r.id, r.card.subCount, r.card.dubCount)), [
      ('show-2', 2, 3),
      ('show-1', 2, 4),
    ]);
    expect(list.updates.last.card.directWatchUrl, tile.directWatchUrl);
    final merged = list.updates.last;
    final original = list.trending.single;
    expect(merged.trend, greaterThan(0));
    expect(merged.trend, original.trend);
    expect(merged.topics, same(original.topics));
    expect(merged.withReleaseTracks(homeCard(2, dub: 30)), same(merged));
  });

  test('weekly and all-time charts keep distinct ranks and complete cards', () {
    final app = AppController();
    addTearDown(app.dispose);
    const tile = AnimeCardItem(
      slug: 'show-1',
      infoUrl: 'https://9anime.ms/info/show-1',
      enTitle: 'Featured',
      jpTitle: '',
      posterUrl: '',
      directWatchUrl: 'https://9anime.ms/watch/show-1/1',
    );
    final ranked = homeCard(2, dub: 8);
    app.seedForTest(
      feed: HomeFeed(
        featured: [tile],
        fresh: [homeCard(2), homeCard(3)],
        topWeek: [homeCard(2), homeCard(1, dub: 3), homeCard(2)],
        topAll: [
          homeCard(3, title: ''),
          ranked,
          ranked,
          homeCard(4, title: ''),
        ],
      ),
    );
    final list = HomeSelection(app, ViewingMode.english, homeDay, Random(1))
      ..start();
    expect(list.trending.map((row) => row.id), ['show-2', 'show-1']);
    expect(list.trending.last.card.dubCount, 3);
    expect(list.trending.last.card.directWatchUrl, tile.directWatchUrl);
    expect(list.allTime.map((row) => row.id), ['show-3', 'show-2']);
    expect(list.allTime.first.card.enTitle, 'Show 3');
    expect(list.allTime.last.card, same(ranked));
  });

  test(
    'a late source cannot delay the main feed and can be disposed safely',
    () async {
      final wait = source.gate = Completer<List<AnimeCardItem>>();
      final app = AppController(
        store: store,
        client: source,
        anilist: api.client,
      );
      await app.refreshHome().timeout(const Duration(seconds: 2));
      expect(app.homeFeed, same(source.feed));
      expect(app.homeLoading, isFalse);
      expect(app.homeCatalog.loading, isTrue);
      app.dispose();
      wait.complete(source.rows);
      await pumpEventQueue();
      expect(store.cachedSeason(ViewingMode.english), isNull);
    },
  );

  test(
    'disabling personalization also drops in-flight account signals and persists on restart',
    () async {
      SharedPreferences.setMockInitialValues({
        'shiori_viewing_mode_v1': ['english', 'aniList'],
      });
      final delayed = Completer<AniListJson>();
      api.respond = (_, vars) =>
          vars['signed'] == true ? delayed.future : _metadata(3);
      final app = AppController(
        store: _SignedStore(),
        client: source,
        anilist: api.client,
      );
      addTearDown(app.dispose);
      await app.bootstrap(fetchRemote: false);
      final signed = app.loadSeason();
      await pumpEventQueue();
      expect(api.variables['viewer'], 51);
      await app.setPersonalizeHome(false);
      await app.loadSeason();
      expect(api.variables['signed'], isFalse);
      expect(api.calls.last.headers.containsKey('Authorization'), isFalse);
      delayed.complete(_metadata(4));
      await signed;
      expect(app.homeCatalog.recent, isEmpty);
      expect(app.anilistAutoSync, isTrue);
      await app.hideRecommendation('show-17');
      await app.hideRecommendation('show-17');
      final restored = AppController(
        store: _SignedStore(),
        client: source,
        anilist: api.client,
      );
      addTearDown(restored.dispose);
      await restored.bootstrap(fetchRemote: false);
      expect(restored.personalizeHome, isFalse);
      expect(restored.hiddenRecommendations, {'show-17'});
      await restored.loadSeason(day: homeDay);
      restored.seedForTest(bookmarks: [source.rows[4]]);
      final feed = HomeSelection(
        restored,
        ViewingMode.english,
        homeDay,
        Random(16),
      )..start();
      while (feed.canAppend) {
        feed.append();
      }
      final ids = [
        ...feed.spotlight,
        ...feed.season,
        ...feed.picks,
      ].map((s) => s.id);
      expect(ids, contains('show-4'));
      expect(ids, isNot(contains('show-17')));
      await restored.restoreRecommendations();
      expect(restored.hiddenRecommendations, isEmpty);
      expect(restored.store.loadHiddenRecommendations(), isEmpty);
    },
  );

  test(
    'archive prefetch runs once and keeps a bounded sample of public genre and chart pages',
    () async {
      await english(useBangumi: true);
      final gate = source.gate = Completer<List<AnimeCardItem>>();
      catalog.primeArchive();
      catalog.primeArchive();
      expect(source.requests, hasLength(2));
      gate.complete([homeCard(3)]);
      await pumpEventQueue();
      source.gate = null;
      catalog.primeArchive();
      expect(source.requests, hasLength(2));
      var i = 100;
      while (catalog.hasMore) {
        source.rows = List.generate(24, (_) => homeCard(i++));
        await catalog.more();
        expect(catalog.englishArchive.length, lessThanOrEqualTo(192));
      }
      final requests = source.requests.skip(1);
      expect(requests.where((r) => r.genres.isNotEmpty), hasLength(20));
      expect(
        requests.map((r) => (r.page, r.sort, r.genres.firstOrNull)).toSet(),
        hasLength(40),
      );
      expect(
        requests.every((r) => r.query.isEmpty && r.genres.length <= 1),
        isTrue,
      );
    },
  );
}
