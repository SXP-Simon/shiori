import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shiori/data/reading/komga_client.dart';
import 'package:shiori/data/reading/komga_store.dart';
import 'package:shiori/l10n/app_language.dart';
import 'package:shiori/ui/reading/komga_screen.dart';
import 'package:shiori_ui/shiori_ui.dart';

import 'support/credential_fixture.dart';
import 'support/shiori_fonts.dart';

const _secretKey = 'sk_test_never_leak_987654321';

Map<String, Object?> _seriesJson({
  String id = 'SER-01',
  String name = 'harbor-notes',
  String title = 'Harbor Notes',
  int booksCount = 4,
  String publisher = 'Botanical Press',
}) => {
  'content': [
    {
      'id': id,
      'name': name,
      'booksCount': booksCount,
      'metadata': {'title': title, 'publisher': publisher},
    },
  ],
};

Map<String, Object?> _booksJson({
  String seriesId = 'SER-01',
  int count = 2,
}) => {
  'content': [
    for (var i = 1; i <= count; i++)
      {
        'id': 'BK-${i.toString().padLeft(2, '0')}',
        'seriesId': seriesId,
        'name': 'Volume $i',
        'number': i,
        'metadata': {'title': 'Volume $i: Morning Tide', 'number': '$i'},
        'media': {'mediaProfile': i.isOdd ? 'EPUB' : 'CBZ', 'pagesCount': 120},
        'readProgress': i == 1
            ? {'page': 48, 'completed': false}
            : {'page': 120, 'completed': true},
      },
  ],
};

Widget _appHost(
  Widget child, {
  Key? appKey,
  AppLanguage language = AppLanguage.en,
  BotanicalPalette palette = BotanicalPalette.coralRose,
  Brightness brightness = Brightness.light,
  double textScale = 1.0,
}) => MaterialApp(
  key: appKey,
  locale: language.locale,
  localizationsDelegates: AppLanguage.localizationsDelegates,
  supportedLocales: AppLanguage.supportedLocales,
  theme: buildNouveauTheme(palette, brightness),
  builder: (context, inner) => MediaQuery(
    data: MediaQuery.of(
      context,
    ).copyWith(textScaler: TextScaler.linear(textScale)),
    child: inner!,
  ),
  home: child,
);

class _ChunkedClient extends http.BaseClient {
  _ChunkedClient(this._handler);
  final Future<http.StreamedResponse> Function(http.BaseRequest request)
  _handler;
  final List<http.BaseRequest> requests = [];

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    requests.add(request);
    return _handler(request);
  }
}

void main() {
  setUpAll(loadShioriFonts);

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('KomgaOrigin.validate', () {
    test('normalizes valid remote HTTPS and allowed local HTTP origins', () {
      expect(
        KomgaOrigin.validate('https://Komga.Example.COM:443/').origin?.value,
        'https://komga.example.com',
      );
      expect(
        KomgaOrigin.validate('https://komga.example.com:8443').origin?.value,
        'https://komga.example.com:8443',
      );
      expect(
        KomgaOrigin.validate('https://komga.example.com').origin?.isLocalHttp,
        isFalse,
      );

      for (final raw in [
        'http://localhost:25600',
        'http://LOCALHOST:80/',
        'http://127.0.0.1:25600',
        'http://[::1]:25600',
        'http://[0:0:0:0:0:0:0:1]:25600',
        'http://10.0.0.5:25600',
        'http://172.16.0.1:25600',
        'http://172.31.255.254:25600',
        'http://192.168.1.42:25600/',
      ]) {
        final result = KomgaOrigin.validate(raw);
        expect(result.error, isNull, reason: raw);
        expect(result.origin!.isLocalHttp, isTrue, reason: raw);
      }

      expect(
        KomgaOrigin.validate('http://[0:0:0:0:0:0:0:1]:25600').origin?.value,
        'http://[::1]:25600',
      );
      expect(
        KomgaOrigin.validate('http://LOCALHOST:80/').origin?.value,
        'http://localhost',
      );
    });

    test(
      'rejects remote HTTP, non-RFC1918 IPs, credentials, query, fragment, and subpath',
      () {
        for (final (raw, expected) in [
          ('', KomgaOriginError.empty),
          ('   ', KomgaOriginError.empty),
          ('ftp://komga.example.com', KomgaOriginError.invalidScheme),
          (
            'https://user:pass@komga.example.com',
            KomgaOriginError.credentialsInUrl,
          ),
          ('http://127.0.0.1@evil.com', KomgaOriginError.credentialsInUrl),
          (
            'https://komga.example.com?api_key=1',
            KomgaOriginError.queryOrFragmentNotAllowed,
          ),
          (
            'https://komga.example.com?',
            KomgaOriginError.queryOrFragmentNotAllowed,
          ),
          (
            'https://komga.example.com#section',
            KomgaOriginError.queryOrFragmentNotAllowed,
          ),
          ('https://komga.example.com/komga', KomgaOriginError.invalidPath),
          ('http://komga.example.com', KomgaOriginError.remoteHttpNotAllowed),
          ('http://1.2.3.4:25600', KomgaOriginError.remoteHttpNotAllowed),
          ('http://127.0.0.2:25600', KomgaOriginError.remoteHttpNotAllowed),
          (
            'http://172.15.255.254:25600',
            KomgaOriginError.remoteHttpNotAllowed,
          ),
          ('http://172.32.0.1:25600', KomgaOriginError.remoteHttpNotAllowed),
          ('http://192.169.0.1:25600', KomgaOriginError.remoteHttpNotAllowed),
          (
            'http://localhost.evil.com:25600',
            KomgaOriginError.remoteHttpNotAllowed,
          ),
          (
            'http://192.168.1.1.nip.io:25600',
            KomgaOriginError.remoteHttpNotAllowed,
          ),
          ('http://0.0.0.0:25600', KomgaOriginError.remoteHttpNotAllowed),
          (
            'http://[::ffff:192.168.1.1]:25600',
            KomgaOriginError.remoteHttpNotAllowed,
          ),
          ('https://komga.example.com:99999', KomgaOriginError.invalidUrl),
        ]) {
          final result = KomgaOrigin.validate(raw);
          expect(result.origin, isNull, reason: raw);
          expect(result.error, expected, reason: raw);
        }
      },
    );
  });

  group('KomgaClient', () {
    test(
      'uses X-API-Key header, blocks redirects, and parses endpoints',
      () async {
        final origin = KomgaOrigin.parse('https://komga.example.com');
        final requests = <http.BaseRequest>[];
        final mock = MockClient((request) async {
          requests.add(request);
          expect(request.followRedirects, isFalse);
          expect(request.headers['X-API-Key'], _secretKey);
          expect(request.url.toString(), isNot(contains(_secretKey)));
          switch (request.url.path) {
            case '/api/v2/users/me':
              return http.Response(
                jsonEncode({
                  'id': 'USR-1',
                  'roles': ['USER', 'FILE_DOWNLOAD'],
                }),
                200,
                headers: {'content-type': 'application/json'},
              );
            case '/api/v1/series':
              expect(request.url.queryParameters, {
                'search': 'Harbor',
                'size': '20',
              });
              return http.Response(jsonEncode(_seriesJson()), 200);
            case '/api/v1/series/SER-01/books':
              expect(request.url.queryParameters, {
                'size': '50',
                'sort': 'metadata.numberSort,asc',
              });
              return http.Response(jsonEncode(_booksJson()), 200);
            default:
              return http.Response('not found', 404);
          }
        });

        final client = KomgaClient(
          origin: origin,
          apiKey: _secretKey,
          httpClient: mock,
        );
        addTearDown(client.close);

        final user = await client.verifyAccount();
        expect(user.canDownloadFiles, isTrue);

        final series = await client.searchSeries('Harbor');
        expect(series.single.displayTitle, 'Harbor Notes');
        expect(series.single.booksCount, 4);
        expect(series.single.publisher, 'Botanical Press');

        final books = await client.listBooks('SER-01');
        expect(books, hasLength(2));
        expect(books.first.mediaProfile, 'EPUB');
        expect(books.first.progressFraction, closeTo(48 / 120, 0.001));
        expect(books.last.completed, isTrue);
        expect(books.last.progressFraction, 1.0);

        expect(
          client.webReaderUrl('BK-01'),
          'https://komga.example.com/book/BK-01/read',
        );
        expect(
          client.fileDownloadUrl('BK-01'),
          'https://komga.example.com/api/v1/books/BK-01/file',
        );
        expect(requests, hasLength(3));
      },
    );

    test('rejects 3xx redirects without following off-host', () async {
      final origin = KomgaOrigin.parse('https://komga.example.com');
      var calls = 0;
      final client = KomgaClient(
        origin: origin,
        apiKey: _secretKey,
        httpClient: _ChunkedClient((request) async {
          calls++;
          expect(request.followRedirects, isFalse);
          return http.StreamedResponse(
            const Stream.empty(),
            302,
            headers: {'location': 'https://evil.example.com/steal'},
          );
        }),
      );
      addTearDown(client.close);

      await expectLater(
        client.verifyAccount(),
        throwsA(
          isA<KomgaException>()
              .having((e) => e.kind, 'kind', KomgaErrorKind.redirectBlocked)
              .having((e) => e.toString(), 'str', isNot(contains(_secretKey))),
        ),
      );
      expect(calls, 1);
    });

    test('maps 401, 403, 429 and rejects invalid IDs', () async {
      final origin = KomgaOrigin.parse('http://192.168.1.10:25600');
      var status = 401;
      final client = KomgaClient(
        origin: origin,
        apiKey: _secretKey,
        httpClient: MockClient((_) async {
          return http.Response(
            'secret $_secretKey',
            status,
            headers: status == 429 ? {'retry-after': '12'} : const {},
          );
        }),
      );
      addTearDown(client.close);

      await expectLater(
        client.verifyAccount(),
        throwsA(
          isA<KomgaException>()
              .having((e) => e.kind, 'kind', KomgaErrorKind.unauthorized)
              .having((e) => e.toString(), 'str', isNot(contains(_secretKey))),
        ),
      );

      status = 403;
      await expectLater(
        client.verifyAccount(),
        throwsA(
          isA<KomgaException>().having(
            (e) => e.kind,
            'kind',
            KomgaErrorKind.forbidden,
          ),
        ),
      );

      status = 429;
      await expectLater(
        client.verifyAccount(),
        throwsA(
          isA<KomgaException>()
              .having((e) => e.kind, 'kind', KomgaErrorKind.rateLimited)
              .having((e) => e.retryAfterSeconds, 'retryAfter', 12),
        ),
      );

      await expectLater(
        client.listBooks('../etc'),
        throwsA(
          isA<KomgaException>().having(
            (e) => e.kind,
            'kind',
            KomgaErrorKind.invalidInput,
          ),
        ),
      );
      expect(() => client.webReaderUrl('a/b'), throwsA(isA<KomgaException>()));
    });

    test('enforces bounded response size and timeout', () async {
      final origin = KomgaOrigin.parse('https://komga.example.com');
      final oversized = KomgaClient(
        origin: origin,
        apiKey: _secretKey,
        maxResponseBytes: 64,
        httpClient: _ChunkedClient((_) async {
          return http.StreamedResponse(
            Stream.fromIterable([
              List<int>.filled(40, 65),
              List<int>.filled(40, 66),
            ]),
            200,
          );
        }),
      );
      addTearDown(oversized.close);
      await expectLater(
        oversized.verifyAccount(),
        throwsA(
          isA<KomgaException>().having(
            (e) => e.kind,
            'kind',
            KomgaErrorKind.responseTooLarge,
          ),
        ),
      );

      final slow = KomgaClient(
        origin: origin,
        apiKey: _secretKey,
        timeout: const Duration(milliseconds: 40),
        httpClient: _ChunkedClient((_) async {
          await Future<void>.delayed(const Duration(milliseconds: 200));
          return http.StreamedResponse(const Stream.empty(), 200);
        }),
      );
      addTearDown(slow.close);
      await expectLater(
        slow.verifyAccount(),
        throwsA(
          isA<KomgaException>().having(
            (e) => e.kind,
            'kind',
            KomgaErrorKind.timeout,
          ),
        ),
      );
    });
  });

  group('KomgaStore', () {
    test(
      'encrypts credentials and isolates origins & history (max 32)',
      () async {
        mockCredentials();
        final store = KomgaStore();
        final serverA = KomgaOrigin.parse('https://a.example.com/');
        final serverB = KomgaOrigin.parse('http://192.168.1.20:25600');

        await store.saveCredential(serverA, 'key_server_a_111');
        await store.saveCredential(serverB, 'key_server_b_222');

        final prefs = await SharedPreferences.getInstance();
        final rawCreds = prefs.getString('reading.komga.credentials.v1') ?? '';
        expect(rawCreds, isNot(contains('key_server_a_111')));
        expect(rawCreds, isNot(contains('key_server_b_222')));

        expect(await store.loadCredential(serverA), 'key_server_a_111');
        expect(await store.loadCredential(serverB), 'key_server_b_222');

        await store.recordLastOpened(
          origin: serverA,
          seriesId: 'S1',
          bookId: 'A-BOOK',
        );
        await store.recordLastOpened(
          origin: serverB,
          seriesId: 'S1',
          bookId: 'B-BOOK',
        );

        expect(await store.lastOpenedBookId(serverA, 'S1'), 'A-BOOK');
        expect(await store.lastOpenedBookId(serverB, 'S1'), 'B-BOOK');

        await store.clearServer(serverA);
        expect(await store.loadCredential(serverA), isNull);
        expect(await store.lastOpenedBookId(serverA, 'S1'), isNull);
        expect(await store.loadCredential(serverB), 'key_server_b_222');
        expect(await store.lastOpenedBookId(serverB, 'S1'), 'B-BOOK');

        // Cap total history at 32 entries.
        for (var i = 0; i < 40; i++) {
          await store.recordLastOpened(
            origin: serverB,
            seriesId: 'SER-$i',
            bookId: 'BK-$i',
          );
        }
        final history = await store.loadHistory();
        expect(history, hasLength(32));
        expect(history.first.seriesId, 'SER-39');
        expect(await store.lastOpenedBookId(serverB, 'SER-0'), isNull);
        expect(await store.lastOpenedBookId(serverB, 'SER-39'), 'BK-39');

        await store.clearHistory(origin: serverB, seriesId: 'SER-39');
        expect(await store.lastOpenedBookId(serverB, 'SER-39'), isNull);
      },
    );
  });

  group('KomgaLibraryScreen UI', () {
    testWidgets(
      'config sheet separates keys, flags LAN HTTP, and hides secrets on 401',
      (t) async {
        mockCredentials();
        t.view.devicePixelRatio = 1;
        t.view.physicalSize = const Size(390, 844);
        addTearDown(t.view.reset);

        await t.pumpWidget(
          _appHost(
            KomgaLibraryScreen(
              clientFactory: (origin, apiKey) => KomgaClient(
                origin: origin,
                apiKey: apiKey,
                httpClient: MockClient(
                  (_) async => http.Response('bad $_secretKey', 401),
                ),
              ),
            ),
          ),
        );
        await t.pumpAndSettle();

        await t.tap(find.text('Connect server'));
        await t.pumpAndSettle();

        final urlField = find.byKey(const ValueKey('komga_url_input'));
        final keyField = find.byKey(const ValueKey('komga_api_key_input'));
        expect(urlField, findsOneWidget);
        expect(keyField, findsOneWidget);

        final editableKey = t.widget<TextField>(keyField);
        expect(editableKey.obscureText, isTrue);
        expect(editableKey.autocorrect, isFalse);
        expect(editableKey.enableIMEPersonalizedLearning, isFalse);
        expect(editableKey.keyboardType, TextInputType.text);

        // Remote HTTP rejected inline.
        await t.enterText(urlField, 'http://komga.example.com');
        await t.enterText(keyField, _secretKey);
        await t.tap(find.text('Verify and connect'));
        await t.pumpAndSettle();
        expect(find.textContaining('https://'), findsWidgets);

        // Local LAN HTTP displays notice banner.
        await t.enterText(urlField, 'http://192.168.1.50:25600');
        await t.pumpAndSettle();
        expect(find.textContaining('Local LAN HTTP detected'), findsOneWidget);

        await t.tap(find.text('Verify and connect'));
        await t.pump();
        await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await t.pumpAndSettle();
        expect(find.textContaining('API key rejected'), findsOneWidget);
        final renderedTexts = find
            .byType(Text)
            .evaluate()
            .map((e) => (e.widget as Text).data ?? '');
        expect(renderedTexts.where((s) => s.contains(_secretKey)), isEmpty);
        expect(t.takeException(), isNull);
      },
    );

    testWidgets(
      'gates raw download link strictly on FILE_DOWNLOAD and records resume',
      (t) async {
        mockCredentials();
        t.view.devicePixelRatio = 1;
        t.view.physicalSize = const Size(390, 844);
        addTearDown(t.view.reset);

        final origin = KomgaOrigin.parse('https://library.example.com');
        final store = KomgaStore();
        await store.saveCredential(origin, _secretKey);
        final openedUrls = <String>[];
        var roles = ['USER'];

        KomgaClient makeClient(KomgaOrigin o, String k) => KomgaClient(
          origin: o,
          apiKey: k,
          httpClient: MockClient((request) async {
            return switch (request.url.path) {
              '/api/v2/users/me' => http.Response(
                jsonEncode({'id': 'U1', 'roles': roles}),
                200,
              ),
              '/api/v1/series' => http.Response(jsonEncode(_seriesJson()), 200),
              '/api/v1/series/SER-01/books' => http.Response(
                jsonEncode(_booksJson()),
                200,
              ),
              _ => http.Response('', 404),
            };
          }),
        );

        await t.pumpWidget(
          _appHost(
            KomgaLibraryScreen(
              initialQuery: 'Harbor',
              store: store,
              clientFactory: makeClient,
              onOpenUrl: (_, url) async {
                openedUrls.add(url);
                return true;
              },
            ),
          ),
        );
        await t.pumpAndSettle();

        expect(find.text('Web reader only'), findsOneWidget);
        expect(find.text('Harbor Notes'), findsOneWidget);

        await t.tap(find.text('Harbor Notes'));
        await t.pumpAndSettle();

        expect(find.text('Volume 1: Morning Tide'), findsOneWidget);
        expect(find.text('Download file'), findsNothing);
        expect(find.textContaining('/api/v1/books/BK-01/file'), findsNothing);

        await t.tap(find.text('Web reader').first);
        await t.pumpAndSettle();
        expect(openedUrls, ['https://library.example.com/book/BK-01/read']);
        expect(await store.lastOpenedBookId(origin, 'SER-01'), 'BK-01');
        expect(find.text('Last opened'), findsOneWidget);

        // Now verify with FILE_DOWNLOAD role granted.
        roles = ['USER', 'FILE_DOWNLOAD'];
        await t.pumpWidget(
          _appHost(
            KomgaLibraryScreen(
              key: const ValueKey('download-allowed'),
              initialQuery: 'Harbor',
              store: store,
              clientFactory: makeClient,
              onOpenUrl: (_, url) async {
                openedUrls.add(url);
                return true;
              },
            ),
            appKey: const ValueKey('app-download-allowed'),
          ),
        );
        await t.pumpAndSettle();

        expect(find.text('File download allowed'), findsOneWidget);
        await t.tap(find.text('Harbor Notes'));
        await t.pumpAndSettle();

        expect(find.text('Download file'), findsWidgets);
        expect(
          find.text('https://library.example.com/api/v1/books/BK-01/file'),
          findsOneWidget,
        );
        expect(t.takeException(), isNull);
      },
    );

    testWidgets(
      'supports narrow 320px 2x text Chinese layout, keyboard scroll, and confirmed reset',
      (t) async {
        mockCredentials();
        t.view.devicePixelRatio = 1;
        t.view.physicalSize = const Size(320, 568);
        addTearDown(t.view.reset);

        final originA = KomgaOrigin.parse('http://10.0.0.8:25600');
        final originB = KomgaOrigin.parse('https://backup.example.com');
        final store = KomgaStore();
        await store.saveCredential(originB, 'key_backup');
        await store.saveCredential(originA, _secretKey);

        final manySeries = {
          'content': [
            for (var i = 1; i <= 16; i++)
              {
                'id': 'SER-$i',
                'name': 'series-$i',
                'booksCount': i + 2,
                'metadata': {'title': '星灯旅馆 第 $i 辑 · 特别增刊', 'publisher': '若叶社'},
              },
          ],
        };

        await t.pumpWidget(
          _appHost(
            KomgaLibraryScreen(
              store: store,
              clientFactory: (origin, apiKey) => KomgaClient(
                origin: origin,
                apiKey: apiKey,
                httpClient: MockClient((request) async {
                  return switch (request.url.path) {
                    '/api/v2/users/me' => http.Response.bytes(
                      utf8.encode(
                        jsonEncode({
                          'id': 'U1',
                          'roles': ['USER'],
                        }),
                      ),
                      200,
                      headers: {
                        'content-type': 'application/json; charset=utf-8',
                      },
                    ),
                    '/api/v1/series' => http.Response.bytes(
                      utf8.encode(jsonEncode(manySeries)),
                      200,
                      headers: {
                        'content-type': 'application/json; charset=utf-8',
                      },
                    ),
                    _ => http.Response('', 404),
                  };
                }),
              ),
            ),
            language: AppLanguage.zh,
            textScale: 2.0,
          ),
        );
        await t.pumpAndSettle();

        expect(find.textContaining('局域网 HTTP'), findsOneWidget);
        expect(find.text('仅网页阅读'), findsOneWidget);

        // Keyboard PageDown scrolls list while search bar is unfocused.
        final scrollable = t.state<ScrollableState>(
          find.byType(Scrollable).first,
        );
        expect(scrollable.position.pixels, 0);
        await t.sendKeyDownEvent(LogicalKeyboardKey.pageDown);
        await t.sendKeyUpEvent(LogicalKeyboardKey.pageDown);
        await t.pumpAndSettle();
        expect(scrollable.position.pixels, greaterThan(0));

        // Open settings and clear only originA with confirmation.
        await t.tap(find.byTooltip('服务器设置'));
        await t.pumpAndSettle();
        await t.tap(find.text('清除当前服务器凭据'));
        await t.pumpAndSettle();
        expect(find.text('清除 Komga 凭据？'), findsOneWidget);
        await t.tap(find.text('清除'));
        await t.pumpAndSettle();

        expect(await store.loadCredential(originA), isNull);
        expect(await store.loadCredential(originB), 'key_backup');
        expect(find.text('尚未连接 Komga 书库'), findsOneWidget);
        expect(t.takeException(), isNull);
      },
    );
  });
}
