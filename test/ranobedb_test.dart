import 'dart:async';
import 'dart:convert';
import 'dart:io' show HttpDate;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shiori/data/reading/ranobedb_client.dart';
import 'package:shiori/data/reading/reading_title.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/ui/reading/ranobedb_screen.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'support/shiori_fonts.dart';

Uint8List _json(Object data) => utf8.encode(jsonEncode(data));

Map<String, Object?> _seriesRow({
  int id = 16428,
  String title = 'Starry Voyage',
  String titleOrig = '星空の旅人',
  String romajiOrig = 'Hoshizora no Tabibito',
  bool hidden = false,
  bool locked = false,
  bool nsfw = false,
  int? bookNsfw,
  int start = 20240417,
  int end = 99999999,
  int count = 2,
  int? anilistId = 42,
  int? malId = 777,
}) => {
  'id': id,
  'hidden': hidden,
  'locked': locked,
  'lang': 'en',
  'title': title,
  'title_orig': titleOrig,
  'romaji_orig': romajiOrig,
  'olang': 'ja',
  'volumes': {'count': count},
  'c_num_books': count,
  'c_start_date': start,
  'c_end_date': end,
  'anilist_id': anilistId,
  'mal_id': malId,
  'nsfw': nsfw,
  'book': {
    'image': {'nsfw': bookNsfw == 1},
  },
};

class _FakeRanobeDbClient extends Fake implements RanobeDbClient {
  @override
  ({DateTime until, Duration delay})? retryWindow;

  final queries = <String>[];
  final requestedIds = <int>[];
  final searchRequests = <Completer<List<RanobeSeriesSummary>>>[];
  final detailRequests = <Completer<RanobeSeriesDetails>>[];

  @override
  Future<List<RanobeSeriesSummary>> search(
    String query, {
    bool refresh = false,
  }) {
    queries.add(query);
    final c = Completer<List<RanobeSeriesSummary>>();
    searchRequests.add(c);
    return c.future;
  }

  @override
  Future<RanobeSeriesDetails> details(int id, {bool refresh = false}) {
    requestedIds.add(id);
    final c = Completer<RanobeSeriesDetails>();
    detailRequests.add(c);
    return c.future;
  }
}

void main() {
  group('RanobeDbClient parsing, filtering and security', () {
    test('formats YYYYMMDD dates safely and rejects impossible values', () {
      expect(RanobeDbClient.formatDate(20240417), '2024-04-17');
      expect(RanobeDbClient.formatDate('20240229'), '2024-02-29'); // leap year
      for (final bad in [
        null,
        0,
        99999999,
        20230229, // non-leap year
        20240230,
        20241301,
        20240010,
        20240400,
        123,
        'not-a-date',
      ]) {
        expect(RanobeDbClient.formatDate(bad), isNull, reason: '$bad');
      }
    });

    test('filters hidden, locked, nsfw and duplicate series records', () {
      final list = RanobeDbClient.decodeSeriesList(
        _json({
          'series': [
            _seriesRow(id: 1, titleOrig: '正常作品'),
            _seriesRow(id: 1, titleOrig: '重复条目'),
            _seriesRow(id: 2, hidden: true),
            _seriesRow(id: 3, locked: true),
            _seriesRow(id: 4, nsfw: true),
            _seriesRow(id: 5, bookNsfw: 1),
            _seriesRow(id: 0, titleOrig: '无效ID'),
            _seriesRow(id: -1, titleOrig: '负ID'),
            _seriesRow(id: 6, title: '', titleOrig: '', romajiOrig: ''),
            _seriesRow(
              id: 7,
              titleOrig: '已完结\u0007系列',
              end: 20250930,
              count: 5,
            ),
          ],
        }),
      );
      expect(list.map((s) => s.id), [1, 7]);
      expect(list[0].startDate, '2024-04-17');
      expect(list[0].endDate, isNull); // 99999999 -> ongoing/unknown
      expect(list[0].matchesAniList(42), isTrue);
      expect(list[0].matchesAniList(99), isFalse);
      expect(list[0].matchesMal(777), isTrue);
      expect(list[0].matchesMal(0), isFalse);
      expect(list[1].displayTitle, '已完结 系列');
      expect(list[1].endDate, '2025-09-30');
      expect(list[1].volumeCount, 5);
    });

    test(
      'decodes details, filters hidden/nsfw volumes and constructs verified URLs only',
      () {
        final detail = RanobeSeriesDetails.decode(
          _json({
            'series': {
              'id': 16428,
              'bookwalker_id': 466428,
              'hidden': false,
              'locked': false,
              'publication_status': 'ongoing',
              'title': 'Starry Voyage',
              'title_orig': '星空の旅人',
              'romaji_orig': 'Hoshizora no Tabibito',
              'anilist_id': 42,
              'mal_id': 777,
              'start_date': 20240417,
              'end_date': 99999999,
              'url': 'https://evil.example/hijack',
              'books': [
                {
                  'id': 101,
                  'title': 'Vol 1',
                  'title_orig': '星空の旅人 1',
                  'c_release_date': 20240417,
                  'lang': 'ja',
                  'edition': '文庫',
                  'hidden': false,
                  'locked': false,
                  'image': {'nsfw': false},
                },
                {'id': 101, 'title': 'Duplicate'},
                {'id': 102, 'title': 'Hidden Vol', 'hidden': true},
                {
                  'id': 103,
                  'title': 'NSFW Vol',
                  'image': {'nsfw': true},
                },
                {
                  'id': 104,
                  'title': 'Vol 2',
                  'title_orig': '星空の旅人 2',
                  'release_date': 99999999,
                  'lang': 'ja',
                },
              ],
            },
          }),
          16428,
        );
        expect(
          detail.seriesUrl.toString(),
          'https://ranobedb.org/series/16428',
        );
        expect(
          detail.bookwalkerUrl.toString(),
          'https://bookwalker.jp/series/466428/list/',
        );
        expect(detail.books.map((b) => b.id), [101, 104]);
        expect(detail.books[0].releaseDate, '2024-04-17');
        expect(detail.books[1].releaseDate, isNull);

        // Non-positive bookwalker_id produces null URL.
        final noStore = RanobeSeriesDetails.decode(
          _json({
            'series': {
              'id': 16428,
              'bookwalker_id': 0,
              'title': 'No Store',
              'books': [],
            },
          }),
          16428,
        );
        expect(noStore.bookwalkerUrl, isNull);

        // Hidden series detail throws unavailable.
        expect(
          () => RanobeSeriesDetails.decode(
            _json({
              'series': {'id': 16428, 'hidden': true, 'title': 'Secret'},
            }),
            16428,
          ),
          throwsA(RanobeDbFailure.unavailable),
        );

        // Mismatched ID throws invalidResponse.
        expect(
          () => RanobeSeriesDetails.decode(
            _json({
              'series': {'id': 99, 'title': 'Wrong'},
            }),
            16428,
          ),
          throwsA(RanobeDbFailure.invalidResponse),
        );
      },
    );

    test(
      'enforces 429 retry window, 1 MiB response bound, no redirects and caches results',
      () async {
        final start = DateTime.utc(2026, 12, 29, 8);
        var now = start;
        var hits = 0;
        final requests = <http.Request>[];
        final client = RanobeDbClient(
          now: () => now,
          clientFactory: () => MockClient((req) async {
            requests.add(req);
            if (++hits == 1) {
              return http.Response(
                '',
                429,
                headers: {
                  'retry-after': HttpDate.format(
                    start.add(const Duration(seconds: 25)),
                  ),
                },
              );
            }
            return http.Response.bytes(
              _json({
                'series': [_seriesRow()],
              }),
              200,
            );
          }),
        );
        await expectLater(
          client.search('Starry'),
          throwsA(RanobeDbFailure.limited),
        );
        now = now.add(const Duration(seconds: 24));
        expect(client.retryWindow?.delay, const Duration(seconds: 1));
        await expectLater(
          client.details(16428),
          throwsA(RanobeDbFailure.limited),
        );
        expect(hits, 1);

        now = now.add(const Duration(seconds: 1));
        final first = await client.search('Starry');
        expect(first, hasLength(1));
        expect(requests.last.url.origin, 'https://ranobedb.org');
        expect(requests.last.url.path, '/api/v0/series');
        expect(requests.last.url.queryParameters, {
          'q': 'Starry',
          'limit': '10',
        });
        expect(requests.last.followRedirects, isFalse);

        // Cached within 15 minutes.
        await client.search('starry');
        expect(hits, 2);

        for (final (response, failure) in [
          (
            http.StreamedResponse(
              const Stream.empty(),
              302,
              headers: {'location': 'https://evil.example/'},
            ),
            RanobeDbFailure.network,
          ),
          (
            http.StreamedResponse(
              const Stream.empty(),
              200,
              contentLength: RanobeDbClient.maxResponseBytes + 1,
            ),
            RanobeDbFailure.invalidResponse,
          ),
          (
            http.StreamedResponse(
              Stream.fromIterable([
                Uint8List(RanobeDbClient.maxResponseBytes),
                Uint8List.fromList([1]),
              ]),
              200,
            ),
            RanobeDbFailure.invalidResponse,
          ),
        ]) {
          final limitedClient = RanobeDbClient(
            clientFactory: () => MockClient.streaming((_, _) async => response),
          );
          await expectLater(limitedClient.search('test'), throwsA(failure));
        }
      },
    );
  });

  group('RanobeDbScreen widget tests', () {
    setUpAll(loadShioriFonts);

    testWidgets(
      'shows ID match badges without auto-opening and displays volumes and BookWalker link at 320px/2x',
      (tester) async {
        final client = _FakeRanobeDbClient();
        final opened = <String>[];
        await tester.binding.setSurfaceSize(const Size(320, 680));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        await tester.pumpWidget(
          MaterialApp(
            theme: buildNouveauTheme(
              BotanicalPalette.coralRose,
              Brightness.dark,
            ),
            locale: AppLanguage.zh.locale,
            localizationsDelegates: AppLanguage.localizationsDelegates,
            supportedLocales: AppLanguage.supportedLocales,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: const TextScaler.linear(2.0)),
              child: child!,
            ),
            home: RanobeDbScreen(
              title: const ReadingTitle(
                name: 'Starry Voyage',
                names: ['Starry Voyage', '星空の旅人'],
                format: ReadingFormat.novel,
                aniListId: 42,
                malId: 777,
              ),
              client: client,
              open: (_, url) async {
                opened.add(url);
                return true;
              },
            ),
          ),
        );
        await tester.pump();

        expect(client.queries, ['Starry Voyage']);
        client.searchRequests.single.complete(
          RanobeDbClient.decodeSeriesList(
            _json({
              'series': [_seriesRow(id: 16428, anilistId: 42, malId: 777)],
            }),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('星空の旅人'), findsOneWidget);
        expect(find.text('AniList 编号一致'), findsOneWidget);
        expect(find.text('MAL 编号一致'), findsOneWidget);
        expect(find.text('共 2 卷'), findsOneWidget);
        expect(opened, isEmpty);
        expect(client.requestedIds, isEmpty);

        // User explicitly opens series details.
        await tester.ensureVisible(find.text('星空の旅人'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('星空の旅人'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 450));

        expect(client.requestedIds, [16428]);
        client.detailRequests.single.complete(
          RanobeSeriesDetails.decode(
            _json({
              'series': {
                'id': 16428,
                'bookwalker_id': 466428,
                'publication_status': 'ongoing',
                'title': 'Starry Voyage',
                'title_orig': '星空の旅人',
                'anilist_id': 42,
                'mal_id': 777,
                'start_date': 20240417,
                'end_date': 99999999,
                'books': [
                  {
                    'id': 101,
                    'title_orig': '星空の旅人 1',
                    'c_release_date': 20240417,
                    'lang': 'ja',
                    'edition': '文庫',
                  },
                  {
                    'id': 102,
                    'title_orig': '星空の旅人 2',
                    'c_release_date': 99999999,
                    'lang': 'ja',
                  },
                ],
              },
            }),
            16428,
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('连载中'), findsOneWidget);
        await tester.ensureVisible(find.text('BOOK☆\u200bWALKER'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('BOOK☆\u200bWALKER'));
        await tester.pumpAndSettle();
        expect(opened.single, 'https://bookwalker.jp/series/466428/list/');

        await tester.ensureVisible(find.text('RanobeDB'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('RanobeDB'));
        await tester.pumpAndSettle();
        expect(opened.last, 'https://ranobedb.org/series/16428');

        await tester.scrollUntilVisible(
          find.text('星空の旅人 2'),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        expect(find.textContaining('发售日未知'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  });
}
