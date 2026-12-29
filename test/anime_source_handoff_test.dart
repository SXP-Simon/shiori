import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shiori/data/anilist/anilist_client.dart';
import 'package:shiori/data/anilist/anilist_models.dart';
import 'package:shiori/data/bangumi_catalog.dart';
import 'package:shiori/data/reading/adaptation_cutoff.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/state/bangumi_session.dart';
import 'package:shiori/ui/bangumi/detail.dart';
import 'package:shiori/ui/reading/anime_source_handoff_card.dart';
import 'package:shiori/ui/screens/anilist_media_detail_screen.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'support/credential_fixture.dart';
import 'support/shiori_fonts.dart';

class _FakeBangumiClient extends BangumiClient {
  @override
  Future<BangumiSubject> subject(int id) async => switch (id) {
    100 => const BangumiSubject(
      id: 100,
      type: 2,
      name: 'Wind Book Journey',
      nameCn: '风之书旅',
      date: '2025-04-01',
      platform: 'TV',
      eps: 12,
    ),
    201 => const BangumiSubject(
      id: 201,
      type: 1,
      name: 'Wind Book Journey',
      nameCn: '风之书旅',
      date: '2020-06-15',
      platform: '轻小说',
      volumes: 9,
      eps: 72,
      relation: '原作',
    ),
    202 => const BangumiSubject(
      id: 202,
      type: 1,
      name: 'Wind Book Journey',
      nameCn: '风之书旅',
      date: '2021-09-10',
      platform: '漫画',
      volumes: 7,
      eps: 68,
      relation: '书籍',
    ),
    _ => throw BangumiError('未找到', 'Not found', status: 404),
  };

  @override
  Future<List<BangumiEpisode>> episodes(int subjectId, {int? type}) async =>
      const [];

  @override
  Future<List<BangumiPerson>> characters(int subjectId) async => const [];

  @override
  Future<List<BangumiPerson>> persons(int subjectId) async => const [];

  @override
  Future<List<BangumiSubject>> recommendations(BangumiSubject subject) async =>
      const [];

  @override
  Future<List<BangumiSubject>> relations(int id) async => id == 100
      ? const [
          BangumiSubject(
            id: 201,
            type: 1,
            name: 'Wind Book Journey',
            nameCn: '风之书旅',
            date: '2020-06-15',
            platform: '轻小说',
            volumes: 9,
            eps: 72,
            relation: '原作',
          ),
          BangumiSubject(
            id: 202,
            type: 1,
            name: 'Wind Book Journey',
            nameCn: '风之书旅',
            date: '2021-09-10',
            platform: '漫画',
            volumes: 7,
            eps: 68,
            relation: '书籍',
          ),
        ]
      : const [];
}

class _MemoryCache extends PublicCatalogCache {
  @override
  Future<void> write(int id, Map<String, dynamic> data) async {}
}

class _FakeAniListClient extends AniListClient {
  @override
  Future<AniListMediaInfo?> fetchMedia({
    int? id,
    int? malId,
    String? search,
    String? token,
    bool includeRichDetails = false,
    bool includeRecommendations = false,
  }) async {
    if (id == 9001) {
      return const AniListMediaInfo(
        id: 9001,
        kind: AniListKind.anime,
        siteUrl: 'https://anilist.co/anime/9001',
        romajiTitle: 'Starlight Corridor',
        englishTitle: 'Starlight Corridor',
        nativeTitle: '星夜回廊',
        format: 'TV',
        episodes: 12,
        relations: [
          AniListRelatedItem(
            id: 9101,
            title: 'Starlight Corridor Novel',
            kind: AniListKind.manga,
            relationType: 'SOURCE',
            format: 'NOVEL',
            year: 2019,
          ),
          AniListRelatedItem(
            id: 9102,
            title: 'Starlight Corridor Manga',
            kind: AniListKind.manga,
            relationType: 'ADAPTATION',
            format: 'MANGA',
            year: 2021,
          ),
        ],
      );
    }
    return null;
  }
}

Widget _app({required Widget home, AppLanguage language = AppLanguage.zh}) {
  return MaterialApp(
    locale: language.locale,
    supportedLocales: AppLanguage.supportedLocales,
    localizationsDelegates: AppLanguage.localizationsDelegates,
    theme: buildNouveauTheme(BotanicalPalette.coralRose, Brightness.light),
    home: home,
  );
}

void main() {
  setUpAll(loadShioriFonts);
  setUp(() {
    mockCredentials();
    SharedPreferences.setMockInitialValues({});
  });

  group('parseAdaptationCutoff', () {
    test('extracts unambiguous volume and chapter boundaries', () {
      final both = parseAdaptationCutoff('Vol 6, Chap 60');
      expect(both.volume, 6);
      expect(both.chapter, 60);
      expect(both.suggestedNextVolume, 7);
      expect(both.suggestedNextChapter, 61);

      final reversed = parseAdaptationCutoff('Ch. 45, Vol. 5');
      expect(reversed.volume, 5);
      expect(reversed.chapter, 45);
      expect(reversed.suggestedNextVolume, 6);
      expect(reversed.suggestedNextChapter, 46);

      final volOnly = parseAdaptationCutoff('Vol. 4');
      expect(volOnly.volume, 4);
      expect(volOnly.chapter, isNull);
      expect(volOnly.suggestedNextVolume, 5);
      expect(volOnly.suggestedNextChapter, isNull);

      final chapOnly = parseAdaptationCutoff('Chapter 28');
      expect(chapOnly.volume, isNull);
      expect(chapOnly.chapter, 28);
      expect(chapOnly.suggestedNextVolume, isNull);
      expect(chapOnly.suggestedNextChapter, 29);
    });

    test('keeps structured integers null for ambiguous notes', () {
      for (final raw in const [
        '',
        'Adapted out of order',
        'Ch.1-10, 15',
        'Vol 6, Chap 60.5',
        '~Vol 5',
        'Vol 1-3, skips Vol 2',
        'Vol 4?',
        'Vol 6, Chap 60; OVA Vol 7',
        'Anime original',
        'N/A',
      ]) {
        final parsed = parseAdaptationCutoff(raw);
        expect(parsed.volume, isNull, reason: 'volume for "$raw"');
        expect(parsed.chapter, isNull, reason: 'chapter for "$raw"');
        expect(parsed.suggestedNextVolume, isNull, reason: 'next vol "$raw"');
        expect(parsed.suggestedNextChapter, isNull, reason: 'next ch "$raw"');
      }
    });
  });

  group('AdaptationCutoffClient', () {
    test(
      'filters adult/hentai records without treating bayesian_rating as adult',
      () async {
        final requests = <Uri>[];
        final httpClient = MockClient((req) async {
          requests.add(req.url);
          if (req.url.path == '/v1/series/search') {
            return http.Response(
              jsonEncode({
                'results': [
                  {
                    'record': {
                      'series_id': 1,
                      'title': 'Blocked Hentai',
                      'genres': [
                        {'genre': 'Hentai'},
                      ],
                    },
                  },
                  {
                    'record': {
                      'series_id': 2,
                      'title': 'Blocked Adult',
                      'genres': [
                        {'genre': 'Adult'},
                      ],
                    },
                  },
                  {
                    'record': {
                      'series_id': 3,
                      'title': 'Blocked Smut Flag',
                      'adult': true,
                    },
                  },
                  {
                    'record': {
                      'series_id': 42,
                      'title': 'Wind Book Journey (Novel)',
                      'type': 'Light Novel',
                      'year': '2020',
                      'bayesian_rating': 8.6,
                      'genres': [
                        {'genre': 'Fantasy'},
                      ],
                    },
                  },
                  {
                    'record': {
                      'series_id': 43,
                      'title': 'Wind Book Journey (Manga)',
                      'type': 'Manga',
                      'year': '2021',
                      'bayesian_rating': 8.1,
                      'genres': [
                        {'genre': 'Fantasy'},
                      ],
                    },
                  },
                  {
                    'record': {
                      'series_id': 44,
                      'title': 'Detail Turns Adult',
                      'type': 'Manga',
                    },
                  },
                ],
              }),
              200,
              headers: {'content-type': 'application/json'},
            );
          }
          if (req.url.path == '/v1/series/42') {
            return http.Response(
              jsonEncode({
                'series_id': 42,
                'title': 'Wind Book Journey',
                'url': 'https://www.mangaupdates.com/series/abc/wind-book',
                'type': 'Light Novel',
                'year': '2020',
                'bayesian_rating': 8.6,
                'genres': [
                  {'genre': 'Fantasy'},
                ],
                'anime': {'start': 'Vol 1, Chap 1', 'end': 'Vol 6, Chap 60'},
              }),
              200,
              headers: {'content-type': 'application/json'},
            );
          }
          if (req.url.path == '/v1/series/43') {
            return http.Response(
              jsonEncode({
                'series_id': 43,
                'title': 'Wind Book Journey',
                'url': 'https://evil.example/phish',
                'type': 'Manga',
                'year': '2021',
                'bayesian_rating': 8.1,
                'genres': [
                  {'genre': 'Fantasy'},
                ],
                'anime': {'start': 'Ch. 1', 'end': 'Adapted out of order'},
              }),
              200,
              headers: {'content-type': 'application/json'},
            );
          }
          if (req.url.path == '/v1/series/44') {
            return http.Response(
              jsonEncode({
                'series_id': 44,
                'title': 'Detail Turns Adult',
                'genres': [
                  {'genre': 'Smut'},
                ],
                'anime': {'start': 'Vol 1', 'end': 'Vol 2'},
              }),
              200,
              headers: {'content-type': 'application/json'},
            );
          }
          return http.Response('not found', 404);
        });

        final mu = AdaptationCutoffClient(client: httpClient);
        final res = await mu.lookup('Wind Book Journey');
        expect(requests.length, 4);
        expect(res.candidates.map((c) => c.seriesId).toList(), [42, 43]);
        expect(res.candidates[0].bayesianRating, 8.6);
        expect(res.candidates[0].endVolume, 6);
        expect(res.candidates[0].endChapter, 60);
        expect(res.candidates[0].suggestedNextVolume, 7);
        expect(res.candidates[0].suggestedNextChapter, 61);
        expect(
          res.candidates[0].url,
          startsWith('https://www.mangaupdates.com/'),
        );
        // Non-MangaUpdates URL must be stripped.
        expect(res.candidates[1].url, isEmpty);
        expect(res.candidates[1].rawEnd, 'Adapted out of order');
        expect(res.candidates[1].endVolume, isNull);
        expect(res.candidates[1].endChapter, isNull);
      },
    );

    test('enforces HTTP 429 Retry-After cooldown without resending', () async {
      var now = DateTime.utc(2026, 12, 29, 10, 0, 0);
      var calls = 0;
      final httpClient = MockClient((req) async {
        calls++;
        if (calls == 1) {
          return http.Response('{}', 429, headers: {'retry-after': '45'});
        }
        return http.Response(
          jsonEncode({'results': []}),
          200,
          headers: {'content-type': 'application/json'},
        );
      });

      final mu = AdaptationCutoffClient(client: httpClient, clock: () => now);

      await expectLater(
        () => mu.lookup('Starlight Corridor'),
        throwsA(
          isA<AdaptationCutoffException>().having(
            (e) => e.kind,
            'kind',
            AdaptationCutoffErrorKind.rateLimited,
          ),
        ),
      );
      expect(calls, 1);

      // Still inside 45s cooldown -> must NOT hit the network.
      now = now.add(const Duration(seconds: 20));
      await expectLater(
        () => mu.lookup('Starlight Corridor'),
        throwsA(isA<AdaptationCutoffException>()),
      );
      expect(calls, 1);
      expect(mu.activeCooldown, const Duration(seconds: 25));

      // After cooldown expires -> request proceeds.
      now = now.add(const Duration(seconds: 26));
      final ok = await mu.lookup('Starlight Corridor');
      expect(calls, 2);
      expect(ok.candidates, isEmpty);
    });

    test(
      'caps SharedPreferences cache at 48 entries with LRU eviction',
      () async {
        var calls = 0;
        final httpClient = MockClient((req) async {
          calls++;
          return http.Response(
            jsonEncode({'results': []}),
            200,
            headers: {'content-type': 'application/json'},
          );
        });

        final mu = AdaptationCutoffClient(client: httpClient);
        for (var i = 0; i < 52; i++) {
          await mu.lookup('Title $i');
        }
        expect(calls, 52);

        final prefs = await SharedPreferences.getInstance();
        final raw =
            jsonDecode(prefs.getString(AdaptationCutoffClient.cachePrefsKey)!)
                as Map<String, dynamic>;
        expect(raw.length, AdaptationCutoffClient.maxCacheEntries);
        expect(raw.containsKey('title 0'), isFalse);
        expect(raw.containsKey('title 3'), isFalse);
        expect(raw.containsKey('title 4'), isTrue);
        expect(raw.containsKey('title 51'), isTrue);

        // Cached read on a new instance triggers zero network calls.
        final mu2 = AdaptationCutoffClient(client: httpClient);
        final hit = await mu2.lookup('Title 51');
        expect(hit.fromCache, isTrue);
        expect(calls, 52);
      },
    );
  });

  group('AnimeSourceHandoffCard & Integrations', () {
    testWidgets(
      'Bangumi detail triggers zero MU calls before tap, disambiguates LN vs Manga, prefills tracker without auto-submit, and fits 320px @ 2.0x',
      (t) async {
        var muCalls = 0;
        final httpClient = MockClient((req) async {
          muCalls++;
          if (req.url.path == '/v1/series/search') {
            return http.Response(
              jsonEncode({
                'results': [
                  {
                    'record': {
                      'series_id': 1001,
                      'title': 'Wind Book Journey',
                      'type': 'Light Novel',
                      'year': '2020',
                    },
                  },
                  {
                    'record': {
                      'series_id': 1002,
                      'title': 'Wind Book Journey',
                      'type': 'Manga',
                      'year': '2021',
                    },
                  },
                ],
              }),
              200,
              headers: {'content-type': 'application/json'},
            );
          }
          if (req.url.path == '/v1/series/1001') {
            return http.Response(
              jsonEncode({
                'series_id': 1001,
                'title': 'Wind Book Journey',
                'url': 'https://www.mangaupdates.com/series/ln1/wind',
                'type': 'Light Novel',
                'year': '2020',
                'anime': {'start': 'Vol 1, Chap 1', 'end': 'Vol 6, Chap 60'},
              }),
              200,
              headers: {'content-type': 'application/json'},
            );
          }
          return http.Response(
            jsonEncode({
              'series_id': 1002,
              'title': 'Wind Book Journey',
              'url': 'https://www.mangaupdates.com/series/mg2/wind',
              'type': 'Manga',
              'year': '2021',
              'anime': {'start': 'Ch. 1', 'end': 'Adapted out of order'},
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        });

        final mu = AdaptationCutoffClient(client: httpClient);
        final session = BangumiSession(client: _FakeBangumiClient());
        final app = AppController(
          bangumi: session,
          catalogCache: _MemoryCache(),
        );
        addTearDown(app.dispose);

        t.view.physicalSize = const Size(320, 740);
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.reset);

        await t.pumpWidget(
          MediaQuery(
            data: const MediaQueryData(
              size: Size(320, 740),
              textScaler: TextScaler.linear(2.0),
            ),
            child: _app(
              home: BangumiDetailScreen(
                controller: app,
                id: 100,
                cutoffClient: mu,
              ),
            ),
          ),
        );
        await t.pumpAndSettle();

        expect(muCalls, 0);
        expect(t.takeException(), isNull);

        // Scroll to the handoff card and verify both LN and Manga appear.
        final checkBtn = find.byKey(const ValueKey('handoff-check-cutoff'));
        await t.scrollUntilVisible(
          checkBtn,
          250,
          scrollable: find.byType(Scrollable).first,
        );
        await t.pumpAndSettle();
        expect(find.text('轻小说'), findsOneWidget);
        expect(find.text('漫画'), findsOneWidget);
        expect(muCalls, 0);

        await t.tap(checkBtn);
        await t.pumpAndSettle();
        expect(muCalls, 3);
        expect(find.textContaining('Vol 6, Chap 60'), findsOneWidget);
        expect(find.textContaining('建议从第 7 卷第 61 话续读'), findsOneWidget);

        // Switch MU match to Manga -> raw ambiguous note shown honestly.
        await t.tap(find.byKey(const ValueKey('handoff-mu-match-1002')));
        await t.pumpAndSettle();
        expect(find.textContaining('Adapted out of order'), findsOneWidget);
        expect(find.textContaining('非标准卷话范围'), findsOneWidget);

        // Switch back to LN and open tracking sheet (prefilled, NOT auto-saved).
        await t.tap(find.byKey(const ValueKey('handoff-mu-match-1001')));
        await t.pumpAndSettle();
        final trackBtn = find.byKey(const ValueKey('handoff-track-bgm-201'));
        await t.ensureVisible(trackBtn);
        await t.pumpAndSettle();
        await t.tap(trackBtn);
        await t.pumpAndSettle();

        // Entry must NOT have been auto-saved.
        expect(session.entry(201), isNull);
        final chaptersField = t.widget<TextField>(
          find.byKey(const ValueKey('bangumi-book-chapters')),
        );
        final volumesField = t.widget<TextField>(
          find.byKey(const ValueKey('bangumi-book-volumes')),
        );
        expect(chaptersField.controller?.text, '60');
        expect(volumesField.controller?.text, '6');
        expect(t.takeException(), isNull);
      },
    );

    testWidgets(
      'AniList anime detail shows handoff card for SOURCE/ADAPTATION books with zero auto MU calls',
      (t) async {
        var muCalls = 0;
        final mu = AdaptationCutoffClient(
          client: MockClient((_) async {
            muCalls++;
            return http.Response(jsonEncode({'results': []}), 200);
          }),
        );
        final app = AppController(
          anilist: _FakeAniListClient(),
          catalogCache: _MemoryCache(),
        );
        addTearDown(app.dispose);

        await t.pumpWidget(
          _app(
            home: AniListMediaDetailScreen(
              controller: app,
              mediaId: 9001,
              cutoffClient: mu,
            ),
          ),
        );
        await t.pumpAndSettle();

        expect(muCalls, 0);
        final handoff = find.byKey(const ValueKey('al-handoff-9001'));
        await t.scrollUntilVisible(
          handoff,
          300,
          scrollable: find.byType(Scrollable).first,
        );
        await t.pumpAndSettle();
        expect(
          find.descendant(
            of: find.byKey(const ValueKey('handoff-candidate-al-9101')),
            matching: find.text('Starlight Corridor Novel'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byKey(const ValueKey('handoff-candidate-al-9102')),
            matching: find.text('Starlight Corridor Manga'),
          ),
          findsOneWidget,
        );
        expect(muCalls, 0);
      },
    );

    testWidgets(
      'shows cooldown message and disables lookup button on HTTP 429',
      (t) async {
        final now = DateTime.utc(2026, 12, 29, 12, 0, 0);
        final mu = AdaptationCutoffClient(
          clock: () => now,
          client: MockClient(
            (_) async =>
                http.Response('{}', 429, headers: {'retry-after': '30'}),
          ),
        );
        await t.pumpWidget(
          _app(
            home: NouveauPage(
              body: AnimeSourceHandoffCard(
                cutoffClient: mu,
                queryAliases: const ['Wind Book Journey'],
                candidates: [
                  SourceWorkCandidate(
                    key: 'cd-1',
                    title: 'Wind Book Journey',
                    mediaBadge: '轻小说',
                    subtitle: '原作 · 2020',
                    isNovel: true,
                    onOpen: () {},
                    onTrack: (_) {},
                  ),
                ],
              ),
            ),
          ),
        );

        final btn = find.byKey(const ValueKey('handoff-check-cutoff'));
        await t.tap(btn);
        await t.pump();
        await t.pump();
        expect(find.textContaining('30 秒后重试'), findsOneWidget);
        expect(t.widget<NouveauButton>(btn).onPressed, isNull);
      },
    );

    testWidgets(
      'drops stale cutoff lookup result when epoch changes mid-flight',
      (t) async {
        final completer = Completer<http.Response>();
        var epoch = 1;
        final mu = AdaptationCutoffClient(
          client: MockClient((req) => completer.future),
        );
        await t.pumpWidget(
          _app(
            home: NouveauPage(
              body: AnimeSourceHandoffCard(
                cutoffClient: mu,
                isRelevant: () => epoch == 1,
                queryAliases: const ['Starlight Corridor'],
                candidates: [
                  SourceWorkCandidate(
                    key: 'test-1',
                    title: 'Starlight Corridor',
                    mediaBadge: '轻小说',
                    subtitle: '原作 · 2020',
                    isNovel: true,
                    onOpen: () {},
                    onTrack: (_) {},
                  ),
                ],
              ),
            ),
          ),
        );

        await t.tap(find.byKey(const ValueKey('handoff-check-cutoff')));
        await t.pump();

        // Simulate account switch before response arrives.
        epoch = 2;
        completer.complete(
          http.Response(
            jsonEncode({
              'results': [
                {
                  'record': {
                    'series_id': 77,
                    'title': 'Stale Title',
                    'type': 'Light Novel',
                  },
                },
              ],
            }),
            200,
          ),
        );
        await t.pumpAndSettle();
        expect(find.text('Stale Title'), findsNothing);
      },
    );
  });
}
