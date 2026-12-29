import 'dart:async';
import 'dart:convert';
import 'dart:io' show HttpDate;

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shiori/data/anilist/anilist_models.dart';
import 'package:shiori/data/reading/mangaupdates_client.dart';
import 'package:shiori/data/reading/mangaupdates_history.dart';
import 'package:shiori/data/reading/reading_title.dart';
import 'package:shiori/data/title_index.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/state/app_controller.dart';
import 'package:shiori/state/bangumi_session.dart';
import 'package:shiori/ui/reading/book_finder.dart';
import 'package:shiori/ui/reading/mangaupdates_screen.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'support/anilist_fixture.dart';
import 'support/shiori_fonts.dart';

const _sampleSearchPayload = {
  'results': [
    {
      'record': {
        'series_id': 66296374554,
        'title': 'Harbor Lanterns',
        'url': 'https://www.mangaupdates.com/series/abc123/harbor-lanterns',
        'description':
            'A quiet <b>coastal</b> mystery.<br>Follows two archivists.',
        'type': 'Manga',
        'year': '2021',
        'genres': [
          {'genre': 'Mystery'},
          {'genre': 'Slice of Life'},
        ],
      },
    },
    {
      'record': {
        'series_id': 2001,
        'title': 'Filtered Adult Entry',
        'url': 'https://www.mangaupdates.com/series/a2001/filtered',
        'type': 'Manga',
        'year': '2022',
        'genres': [
          {'genre': 'Drama'},
          {'genre': 'Adult'},
        ],
      },
    },
    {
      'record': {
        'series_id': 2002,
        'title': 'Filtered Hentai Entry',
        'type': 'Doujinshi',
        'genres': [
          {'genre': 'Hentai'},
        ],
      },
    },
    {
      'record': {
        'series_id': 2003,
        'title': 'Filtered Smut Entry',
        'type': 'Manga',
        'genres': [
          {'genre': 'Smut'},
        ],
      },
    },
    {
      'record': {
        'series_id': 2004,
        'title': 'Filtered Erotica Entry',
        'type': 'Manga',
        'genres': [
          {'genre': 'Erotica'},
        ],
      },
    },
    {
      'record': {
        'series_id': 2005,
        'title': 'Filtered Flag Entry',
        'type': 'Manga',
        'adult': true,
        'genres': [
          {'genre': 'Fantasy'},
        ],
      },
    },
    {
      'record': {
        'series_id': 2006,
        'title': 'Filtered Doujinshi Tag Entry',
        'type': 'Manga',
        'genres': [
          {'genre': 'Doujinshi'},
        ],
      },
    },
    {
      'record': {
        'series_id': 3001,
        'title': 'Harbor Lanterns: Side Notes',
        'url': 'http://www.mangaupdates.com/series/unsafe/http',
        'type': 'Novel',
        'year': 2023,
        'genres': [
          {'genre': 'Mystery'},
        ],
      },
    },
  ],
};

const _sampleSeriesPayload = {
  'series_id': 66296374554,
  'title': 'Harbor Lanterns',
  'url': 'https://www.mangaupdates.com/series/abc123/harbor-lanterns',
  'type': 'Manga',
  'year': '2021',
  'status': '12 Volumes (Ongoing)',
  'latest_chapter': 94,
  'anime': {'start': 'Vol 1, Chap 1 (S1)', 'end': 'Vol 5, Chap 42 (S1)'},
  'associated': [
    {'title': '港の灯台'},
    {'title': 'Harbor Lanterns'},
    {'title': 'Minato no Toudai'},
  ],
  'genres': [
    {'genre': 'Mystery'},
    {'genre': 'Slice of Life'},
  ],
  'publishers': [
    {
      'publisher_name': 'Example Press',
      'type': 'Original',
      'url': 'https://evil.example/redirect',
    },
    {
      'publisher_name': 'Yen Press',
      'type': 'English',
      'url': 'https://yenpress.com/titles/harbor-lanterns',
    },
  ],
  'description':
      'See <a href="https://evil.example/phish">details</a>.<br><br>Two archivists catalog lighthouse logs.',
};

Widget _host(
  Widget child, {
  AppLanguage language = AppLanguage.zh,
  double scale = 1.0,
  Brightness brightness = Brightness.light,
}) => MaterialApp(
  locale: language.locale,
  localizationsDelegates: AppLanguage.localizationsDelegates,
  supportedLocales: AppLanguage.supportedLocales,
  theme: buildNouveauTheme(BotanicalPalette.azure, brightness),
  builder: (context, inner) => MediaQuery(
    data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
    child: inner!,
  ),
  home: child,
);

void main() {
  setUpAll(() async {
    await loadShioriFonts();
    PackageInfo.setMockInitialValues(
      appName: 'Shiori',
      packageName: 'io.shiori.nouveau.shiori',
      version: '0.0.9',
      buildNumber: '1',
      buildSignature: '',
    );
  });

  group('MangaUpdatesClient unit', () {
    test(
      'parses search results, strips HTML, filters adult genres and unsafe URLs',
      () async {
        final requests = <http.Request>[];
        final mock = MockClient((req) async {
          requests.add(req);
          return http.Response(
            jsonEncode(_sampleSearchPayload),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        });
        final client = MangaUpdatesClient(client: mock);
        addTearDown(client.close);

        final items = await client.searchSeries('Harbor Lanterns');
        expect(requests, hasLength(1));
        expect(requests.single.method, 'POST');
        expect(
          requests.single.url.toString(),
          'https://api.mangaupdates.com/v1/series/search',
        );
        expect(requests.single.followRedirects, isFalse);
        expect(jsonDecode(requests.single.body), {
          'search': 'Harbor Lanterns',
          'perpage': 10,
        });

        expect(items.map((e) => e.seriesId), [66296374554, 3001]);
        expect(
          items.first.description,
          'A quiet coastal mystery.\nFollows two archivists.',
        );
        expect(
          items.first.url,
          'https://www.mangaupdates.com/series/abc123/harbor-lanterns',
        );
        // HTTP URL is dropped rather than blindly opened.
        expect(items.last.url, isEmpty);
        expect(items.last.year, '2023');
      },
    );

    test(
      'parses series detail, anime range, chapter formats, and publisher whitelist',
      () async {
        final mock = MockClient(
          (req) async => http.Response(
            jsonEncode(_sampleSeriesPayload),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          ),
        );
        final client = MangaUpdatesClient(client: mock);
        addTearDown(client.close);

        final series = await client.fetchSeries(66296374554);
        expect(series.seriesId, 66296374554);
        expect(series.anime.start, 'Vol 1, Chap 1 (S1)');
        expect(series.anime.end, 'Vol 5, Chap 42 (S1)');
        expect(series.status, '12 Volumes (Ongoing)');
        expect(series.latestChapter, '94');
        expect(series.associatedTitles, ['港の灯台', 'Minato no Toudai']);
        expect(
          series.description,
          'See details.\n\nTwo archivists catalog lighthouse logs.',
        );
        expect(series.publishers, hasLength(2));
        expect(series.publishers[0].url, isEmpty);
        expect(
          series.publishers[1].url,
          'https://yenpress.com/titles/harbor-lanterns',
        );
      },
    );

    test('rejects direct fetch of restricted adult series', () async {
      final mock = MockClient(
        (_) async => http.Response(
          jsonEncode({
            'series_id': 99,
            'title': 'Hidden',
            'genres': [
              {'genre': 'Smut'},
            ],
          }),
          200,
        ),
      );
      final client = MangaUpdatesClient(client: mock);
      addTearDown(client.close);

      await expectLater(
        () => client.fetchSeries(99),
        throwsA(
          isA<MangaUpdatesError>().having(
            (e) => e.kind,
            'kind',
            MangaUpdatesErrorKind.restricted,
          ),
        ),
      );
    });

    test('validates external URLs strictly', () {
      expect(
        MangaUpdatesClient.safeSeriesUrl(
          'https://www.mangaupdates.com/series/x7y8z/sample-title',
        ),
        'https://www.mangaupdates.com/series/x7y8z/sample-title',
      );
      for (final bad in [
        'http://www.mangaupdates.com/series/x7y8z/sample',
        'https://mangaupdates.com.evil.example/series/x7y8z',
        'https://user@www.mangaupdates.com/series/x7y8z',
        'https://www.mangaupdates.com:8443/series/x7y8z',
        'https://www.mangaupdates.com/authors/123',
        r'https://www.mangaupdates.com/series/a\b',
        'javascript:alert(1)',
        'https://evil.example/series/x7y8z',
      ]) {
        expect(MangaUpdatesClient.safeSeriesUrl(bad), isEmpty, reason: bad);
      }
      expect(
        MangaUpdatesClient.safePublisherUrl('https://bookwalker.jp/series/12'),
        'https://bookwalker.jp/series/12',
      );
      expect(
        MangaUpdatesClient.safePublisherUrl('https://phish.example/login'),
        isEmpty,
      );
    });

    test(
      'honors 429 Retry-After seconds and HTTP-date without auto-retrying',
      () async {
        var now = DateTime.utc(2026, 12, 29, 8, 0, 0);
        var calls = 0;
        final mock = MockClient((req) async {
          calls++;
          if (calls == 1) {
            return http.Response('{}', 429, headers: {'retry-after': '12'});
          }
          if (calls == 2) {
            return http.Response(
              '{}',
              429,
              headers: {
                'retry-after': HttpDate.format(
                  now.add(const Duration(seconds: 30)),
                ),
              },
            );
          }
          return http.Response(jsonEncode(_sampleSearchPayload), 200);
        });
        final client = MangaUpdatesClient(client: mock, clock: () => now);
        addTearDown(client.close);

        await expectLater(
          () => client.searchSeries('Harbor'),
          throwsA(
            isA<MangaUpdatesError>()
                .having(
                  (e) => e.kind,
                  'kind',
                  MangaUpdatesErrorKind.rateLimited,
                )
                .having((e) => e.retryAfterSeconds, 'retryAfterSeconds', 12),
          ),
        );
        expect(calls, 1);

        // Inside cooldown window: no second request leaves the client.
        now = now.add(const Duration(seconds: 5));
        await expectLater(
          () => client.fetchSeries(66296374554),
          throwsA(
            isA<MangaUpdatesError>()
                .having(
                  (e) => e.kind,
                  'kind',
                  MangaUpdatesErrorKind.rateLimited,
                )
                .having((e) => e.retryAfterSeconds, 'retryAfterSeconds', 7),
          ),
        );
        expect(calls, 1);

        // After cooldown expires: HTTP-date Retry-After is respected.
        now = now.add(const Duration(seconds: 8));
        await expectLater(
          () => client.searchSeries('Harbor'),
          throwsA(
            isA<MangaUpdatesError>().having(
              (e) => e.kind,
              'kind',
              MangaUpdatesErrorKind.rateLimited,
            ),
          ),
        );
        expect(calls, 2);

        now = now.add(const Duration(seconds: 31));
        final items = await client.searchSeries('Harbor');
        expect(items, isNotEmpty);
        expect(calls, 3);
      },
    );

    test(
      'enforces 1 MiB response bound on both declared length and streamed body',
      () async {
        final oversizedHeader = MockClient.streaming((req, body) async {
          return http.StreamedResponse(
            const Stream.empty(),
            200,
            contentLength: MangaUpdatesClient.maxResponseBytes + 1,
          );
        });
        final clientA = MangaUpdatesClient(client: oversizedHeader);
        addTearDown(clientA.close);
        await expectLater(
          () => clientA.searchSeries('Harbor'),
          throwsA(
            isA<MangaUpdatesError>().having(
              (e) => e.kind,
              'kind',
              MangaUpdatesErrorKind.tooLarge,
            ),
          ),
        );

        final chunk = List<int>.filled(256 * 1024, 0x41);
        final oversizedStream = MockClient.streaming((req, body) async {
          return http.StreamedResponse(
            Stream.fromIterable([
              chunk,
              chunk,
              chunk,
              chunk,
              [0x41],
            ]),
            200,
          );
        });
        final clientB = MangaUpdatesClient(client: oversizedStream);
        addTearDown(clientB.close);
        await expectLater(
          () => clientB.fetchSeries(1),
          throwsA(
            isA<MangaUpdatesError>().having(
              (e) => e.kind,
              'kind',
              MangaUpdatesErrorKind.tooLarge,
            ),
          ),
        );
      },
    );

    test(
      'caches responses briefly within TTL and rejects invalid queries',
      () async {
        var now = DateTime.utc(2026, 12, 29, 8, 0, 0);
        var calls = 0;
        final mock = MockClient((req) async {
          calls++;
          return http.Response(jsonEncode(_sampleSearchPayload), 200);
        });
        final client = MangaUpdatesClient(
          client: mock,
          cacheTtl: const Duration(minutes: 5),
          clock: () => now,
        );
        addTearDown(client.close);

        await expectLater(
          () => client.searchSeries('https://example.org/book'),
          throwsA(
            isA<MangaUpdatesError>().having(
              (e) => e.kind,
              'kind',
              MangaUpdatesErrorKind.invalidQuery,
            ),
          ),
        );
        expect(calls, 0);

        await client.searchSeries('Harbor Lanterns');
        await client.searchSeries('harbor lanterns');
        expect(calls, 1);

        now = now.add(const Duration(minutes: 6));
        await client.searchSeries('Harbor Lanterns');
        expect(calls, 2);
      },
    );
  });

  group('MangaUpdatesHistory', () {
    test(
      'caps at 32 entries, separates anime/book keys, recovers corrupted prefs, and clears',
      () async {
        SharedPreferences.setMockInitialValues({});
        var tick = 1;
        final history = MangaUpdatesHistory(
          clock: () => DateTime.fromMillisecondsSinceEpoch(tick++ * 1000),
        );

        for (var i = 1; i <= 35; i++) {
          await history.record(
            'book:bgm:$i',
            MangaUpdatesSeries(seriesId: 1000 + i, title: 'Series $i'),
          );
        }
        final all = await history.loadAll();
        expect(all.length, MangaUpdatesHistory.maxEntries);
        expect(all.containsKey('book:bgm:1'), isFalse);
        expect(all.containsKey('book:bgm:3'), isFalse);
        expect(all.containsKey('book:bgm:4'), isTrue);
        expect(all['book:bgm:35']?.seriesId, 1035);

        const bookTitle = ReadingTitle(
          name: 'Harbor Lanterns',
          names: ['Harbor Lanterns'],
          bangumiId: 42,
        );
        const animeTitle = ReadingTitle(
          name: 'Harbor Lanterns',
          names: ['Harbor Lanterns'],
          bangumiId: 42,
          animeHint: true,
        );
        expect(
          MangaUpdatesHistory.bookKeyFor(bookTitle),
          isNot(MangaUpdatesHistory.bookKeyFor(animeTitle)),
        );

        await history.remove('book:bgm:35');
        expect(await history.lookup('book:bgm:35'), isNull);

        await history.clear();
        expect(await history.loadAll(), isEmpty);

        SharedPreferences.setMockInitialValues({
          MangaUpdatesHistory.storageKey: '{not-valid-json',
        });
        expect(await history.loadAll(), isEmpty);
      },
    );
  });

  group('MangaUpdates UI', () {
    test(
      'ReadingTitle source hints accept public anime while keeping book factories null',
      () {
        const anime = BangumiSubject(
          id: 77,
          type: 2,
          name: '港の灯台',
          nameCn: '港口灯塔',
          aliases: ['Harbor Lanterns'],
        );
        expect(ReadingTitle.fromBangumi(anime, anime.title), isNull);
        final bgmHint = ReadingTitle.sourceHintFromBangumi(anime, anime.title)!;
        expect(bgmHint.animeHint, isTrue);
        expect(bgmHint.bangumiId, 77);
        expect(bgmHint.names, ['港の灯台', '港口灯塔', 'Harbor Lanterns']);

        expect(
          ReadingTitle.sourceHintFromBangumi(
            const BangumiSubject(
              id: 78,
              type: 2,
              name: 'Restricted',
              nsfw: true,
            ),
            'Restricted',
          ),
          isNull,
        );

        final alAnime = AniListMediaInfo.fromGraphQl({
          'id': 88,
          'idMal': 99,
          'type': 'ANIME',
          'format': 'TV',
          'title': {
            'native': '港の灯台',
            'english': 'Harbor Lanterns',
            'romaji': 'Minato no Toudai',
          },
        });
        expect(ReadingTitle.fromAniList(alAnime, alAnime.bestTitle), isNull);
        final alHint = ReadingTitle.sourceHintFromAniList(
          alAnime,
          alAnime.bestTitle,
        )!;
        expect(alHint.animeHint, isTrue);
        expect((alHint.aniListId, alHint.malId), (88, 99));
      },
    );

    testWidgets(
      'BookFinderButton triggers MangaUpdates only on tap, highlights anime range, persists history, and clears',
      (t) async {
        SharedPreferences.setMockInitialValues({});
        final api = AniListFixture();
        final dio = Dio();
        addTearDown(() => dio.close(force: true));
        final app = AppController(
          anilist: api.client,
          bangumi: BangumiSession(client: BangumiClient(dio: dio)),
          titleIndex: TitleIndex(load: () async => ''),
        );
        addTearDown(app.dispose);
        await t.runAsync(() => app.bootstrap(fetchRemote: false));

        final requests = <http.Request>[];
        final mock = MockClient((req) async {
          requests.add(req);
          final payload = req.url.path.endsWith('/series/search')
              ? _sampleSearchPayload
              : _sampleSeriesPayload;
          return http.Response.bytes(
            utf8.encode(jsonEncode(payload)),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        });
        final client = MangaUpdatesClient(client: mock);
        addTearDown(client.close);
        final history = MangaUpdatesHistory();

        final launches = <Uri>[];
        const channel = MethodChannel('plugins.flutter.io/url_launcher');
        final messenger = t.binding.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(channel, (call) async {
          if (call.method != 'launch') return false;
          launches.add(Uri.parse(call.arguments['url'] as String));
          return true;
        });
        addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

        t.view.devicePixelRatio = 1;
        t.view.physicalSize = const Size(390, 844);
        addTearDown(t.view.reset);

        const title = ReadingTitle(
          name: '港口灯塔',
          names: ['Harbor Lanterns', '港の灯台', '港口灯塔'],
          bangumiId: 77,
          animeHint: true,
        );

        await t.pumpWidget(
          _host(
            NouveauPage(
              body: Center(
                child: BookFinderButton(
                  controller: app,
                  title: title,
                  mangaUpdatesClient: client,
                  mangaUpdatesHistory: history,
                ),
              ),
            ),
          ),
        );
        await t.pumpAndSettle();

        expect(requests, isEmpty);
        await t.tap(find.text('原作核对'));
        await t.pumpAndSettle();
        expect(requests, isEmpty);

        await t.tap(find.text('MangaUpdates'));
        await t.pumpAndSettle();
        expect(find.byType(MangaUpdatesScreen), findsOneWidget);
        expect(requests, hasLength(1));
        expect(find.text('Harbor Lanterns'), findsWidgets);
        expect(find.text('Filtered Adult Entry'), findsNothing);

        await t.tap(
          find.descendant(
            of: find.byType(PrismListRow),
            matching: find.text('Harbor Lanterns'),
          ),
        );
        await t.pumpAndSettle();
        expect(requests, hasLength(2));
        expect(find.text('动画改编起止卷话'), findsOneWidget);
        expect(find.text('Vol 1, Chap 1 (S1)'), findsOneWidget);
        expect(find.text('Vol 5, Chap 42 (S1)'), findsOneWidget);
        expect(find.text('12 Volumes (Ongoing)'), findsOneWidget);
        expect(find.text('94'), findsOneWidget);

        await t.ensureVisible(find.text('在 MangaUpdates 查看'));
        await t.pumpAndSettle();
        await t.tap(find.text('在 MangaUpdates 查看'));
        await t.pumpAndSettle();
        expect(
          launches.single.toString(),
          'https://www.mangaupdates.com/series/abc123/harbor-lanterns',
        );

        // Return to list via back navigation (PopScope) and verify history banner.
        await t.binding.handlePopRoute();
        await t.pumpAndSettle();
        expect(find.byType(MangaUpdatesScreen), findsOneWidget);
        await t.scrollUntilVisible(
          find.text('上次核对'),
          -200,
          scrollable: find.byType(Scrollable).first,
        );
        expect(find.text('上次核对'), findsOneWidget);

        // Switch alias via showReadingTitlePicker.
        await t.ensureVisible(find.text('切换别名'));
        await t.tap(find.text('切换别名'));
        await t.pumpAndSettle();
        await t.tap(find.text('港の灯台').last);
        await t.pumpAndSettle();
        expect(requests, hasLength(3));
        expect(jsonDecode(requests.last.body)['search'], '港の灯台');

        // Clear saved lookup via confirmation dialog.
        await t.tap(find.byIcon(Icons.history_toggle_off_rounded));
        await t.pumpAndSettle();
        await t.tap(find.text('清除'));
        await t.pumpAndSettle();
        expect(find.text('上次核对'), findsNothing);
        expect(
          await history.lookup(MangaUpdatesHistory.bookKeyFor(title)),
          isNull,
        );
        expect(t.takeException(), isNull);
      },
    );

    testWidgets(
      'handles 429 retry banner and stays readable at 320px width and 2x text scale',
      (t) async {
        SharedPreferences.setMockInitialValues({});
        var now = DateTime.utc(2026, 12, 29, 8, 0, 0);
        var attempt = 0;
        final mock = MockClient((req) async {
          attempt++;
          if (attempt == 1) {
            return http.Response('{}', 429, headers: {'retry-after': '10'});
          }
          return http.Response(jsonEncode(_sampleSearchPayload), 200);
        });
        final client = MangaUpdatesClient(client: mock, clock: () => now);
        addTearDown(client.close);

        t.view.devicePixelRatio = 1;
        t.view.physicalSize = const Size(320, 640);
        addTearDown(t.view.reset);

        await t.pumpWidget(
          _host(
            MangaUpdatesScreen(
              title: const ReadingTitle(
                name: 'Harbor Lanterns',
                names: ['Harbor Lanterns', '港の灯台'],
                bangumiId: 91,
              ),
              client: client,
            ),
            language: AppLanguage.en,
            scale: 2.0,
          ),
        );
        await t.pumpAndSettle();
        expect(find.text('Rate limited'), findsOneWidget);
        expect(attempt, 1);

        now = now.add(const Duration(seconds: 11));
        await t.ensureVisible(find.text('Retry'));
        await t.tap(find.text('Retry'));
        await t.pumpAndSettle();
        expect(attempt, 2);
        expect(find.text('Harbor Lanterns'), findsWidgets);
        expect(t.takeException(), isNull);
      },
    );
  });
}
