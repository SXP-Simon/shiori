import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shiori/data/reading/komga.dart';
import 'package:shiori/data/reading/local_book_picker.dart';

import 'komga_fixtures.dart';

const _address = 'https://books.example:8443/shelf/komga/';
const _key = 'test-only-123';
const _zip = [80, 75, 3, 4, 10, 12];

KomgaClient _session(http.Client client, {String address = _address}) {
  final session = KomgaClient(address: address, apiKey: _key, client: client);
  addTearDown(session.close);
  return session;
}

Future<KomgaBook> _volume(KomgaClient session) async {
  await session.verify();
  final page = await session.search('第一话', scope: KomgaSearch.books);
  return page.items.single as KomgaBook;
}

void main() {
  test('accepts only a clean HTTPS base and a header-safe key', () {
    final network = MockClient((_) async => fail('no request'));
    for (final address in [
      '',
      'http://books.example',
      'https://name:secret@books.example',
      'https://@books.example',
      'https://books.example?x=1',
      'https://books.example/$_key',
      'https://books.example#api',
      'https://books.example:65536',
      'https://books.example:0',
      'https://books.example//other',
      'https://books.example/path/../other',
      'https://books.example/path/%2E',
      'https://books.example///',
      'https://books.example\u0000',
      'https://127.999.1.2',
      'https://www..example/',
      'https://books.example/https://other.example',
    ]) {
      expect(
        () => _session(network, address: address),
        throwsA(KomgaFailure.address),
        reason: address,
      );
    }
    for (final key in ['', 'tiny', 'fake key!', 'key-value\r\nHost:bad']) {
      expect(
        () => KomgaClient(address: _address, apiKey: key, client: network),
        throwsA(KomgaFailure.key),
      );
    }
    for (final address in [
      'https://server',
      'https://192.168.1.1:443/app/',
      'https://[::1]:8443',
    ]) {
      expect(
        _session(network, address: address).host,
        Uri.parse(address).authority,
      );
    }
  });

  test(
    'verifies FILE_DOWNLOAD before sending any title and rechecks denial',
    () async {
      var success = false;
      final requests = <http.Request>[];
      final session = _session(
        MockClient((request) async {
          requests.add(request);
          return success
              ? komgaAccount()
              : komgaAccount(['USER', 'PAGE_STREAMING']);
        }),
      );
      Future<KomgaPage> search() =>
          session.search('星见', scope: KomgaSearch.series);
      expect(requests, isEmpty);
      await expectLater(search(), throwsA(KomgaFailure.permission));
      await expectLater(session.verify(), throwsA(KomgaFailure.permission));
      success = true;
      await session.verify();
      success = false;
      await expectLater(session.verify(), throwsA(KomgaFailure.permission));
      await expectLater(search(), throwsA(KomgaFailure.permission));
      expect(requests, hasLength(3));
      for (final request in requests) {
        expect(request.method, 'GET');
        expect(request.url.toString(), '${_address}api/v2/users/me');
        expect(request.bodyBytes, isEmpty);
      }
    },
  );

  testWidgets(
    'search and paging honor server prefix, metadata, locale and scoped series ID',
    (_) async {
      final requests = <http.Request>[];
      final session = _session(
        MockClient((request) async {
          requests.add(request);
          return switch (requests.length) {
            1 => komgaAccount(),
            2 => komgaRows([komgaSeries], last: false),
            3 => komgaRows([], page: 1),
            4 => komgaRows([
              {...komgaBook, 'seriesId': 'elsewhere'},
              komgaBook,
            ]),
            _ => http.Response.bytes(
              _zip,
              200,
              headers: {'content-type': 'application/zip'},
            ),
          };
        }),
      );
      await session.verify();
      for (final query in [
        '',
        'https://bad.example',
        'name $_key',
        'access_token=secret',
        '书' * 161,
      ]) {
        await expectLater(
          session.search(query, scope: KomgaSearch.series),
          throwsA(KomgaFailure.query),
        );
      }
      final first = await session.search(' 星见 ', scope: KomgaSearch.series);
      expect(first.nextPage, 1);
      final series = first.items.single as KomgaSeries;
      expect(series.title, '星见手札');
      expect(series.count, 2);
      final last = await session.search(
        '星见',
        scope: KomgaSearch.series,
        page: first.nextPage!,
      );
      expect(last.nextPage, isNull);
      final book = (await session.volumes(series)).items.single as KomgaBook;
      expect(book.title, '第一话');
      expect(book.series, series.title);
      expect(book.format, LocalBookFormat.cbz);
      expect(book.sizeBytes, _zip.length);
      expect(requests, hasLength(4));
      expect(await session.download(book), _zip);
      expect(requests.map((request) => request.method), [
        'GET',
        'POST',
        'POST',
        'POST',
        'GET',
      ]);
      for (final request in requests) {
        expect(request.url.toString(), startsWith('${_address}api/'));
        expect(request.url.toString(), isNot(contains(_key)));
        expect(request.followRedirects, isFalse);
        expect(request.maxRedirects, 0);
        expect(request.headers['X-API-Key'], _key);
        expect(request.headers['authorization'], isNull);
        expect(request.headers['cookie'], isNull);
        expect(request.headers['cache-control'], 'no-store');
      }
      expect(requests[1].url.path, endsWith('/v1/series/list'));
      expect(requests[1].url.queryParameters, {'page': '0', 'size': '20'});
      expect(requests[2].url.queryParameters['page'], '1');
      final filters = {
        'deleted': {'operator': 'isFalse'},
      };
      expect(jsonDecode(utf8.decode(requests[1].bodyBytes)), {
        'fullTextSearch': '星见',
        'condition': filters,
      });
      expect(requests[3].url.path, endsWith('/v1/books/list'));
      expect(
        requests[3].url.queryParameters['sort'],
        'metadata.numberSort,asc',
      );
      expect(jsonDecode(requests[3].body), {
        'condition': {
          'allOf': [
            filters,
            {
              'seriesId': {'operator': 'is', 'value': 's1'},
            },
          ],
        },
      });
      expect(requests.last.url.path, endsWith('/v1/books/b1/file'));
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.iOS,
      TargetPlatform.android,
    }),
  );

  test(
    'display numbers preserve catalog strings without guessing from sort order',
    () async {
      final values = <Object?>[
        '  005  ',
        '05.5',
        'EX',
        '# 06',
        '\u202e第七话\u2069',
        '  \t ',
        8,
        null,
        'x' * 513,
      ];
      final session = _session(
        MockClient((request) async {
          if (request.url.path.endsWith('/me')) return komgaAccount();
          return komgaRows([
            for (final (i, number) in values.indexed)
              {
                ...komgaBook,
                'id': 'b$i',
                'number': i + 1,
                'metadata': {
                  'title': '月光',
                  'number': number,
                  'numberSort': i + .5,
                },
              },
          ]);
        }),
      );
      await session.verify();
      final result = await session.search('月光', scope: KomgaSearch.books);
      expect(result.items.cast<KomgaBook>().map((book) => book.number), [
        '005',
        '05.5',
        'EX',
        '# 06',
        '第七话',
        '',
        '',
        '',
        '',
      ]);
    },
  );

  test(
    'discards links, invalid IDs, deleted or mismatched files and binds selection to one session',
    () async {
      final rows = [
        for (final link in [
          '//other.example',
          'https://bad.example/file',
          'file:///app/file',
        ])
          {...komgaBook, 'url': link},
        for (final id in ['..', '/book', 'https://other.example', '%2f', 'x#q'])
          {...komgaBook, 'id': id},
        {...komgaBook, 'deleted': true},
        {...komgaBook, 'sizeBytes': -1},
        {
          ...komgaBook,
          'url': r'C:\Books\1.cbz',
          'metadata': {'title': '  '},
        },
      ];
      final session = _session(
        MockClient(
          (request) async => switch (request.url.pathSegments.last) {
            'me' => komgaAccount(),
            _ =>
              request.url.path.contains('/series/')
                  ? komgaRows([komgaSeries])
                  : komgaRows(rows),
          },
        ),
      );
      final book = await _volume(session);
      expect(book.title, 'Chapter 1');
      final series =
          (await session.search('星见', scope: KomgaSearch.series)).items.single
              as KomgaSeries;
      var calls = 0;
      final other = _session(
        MockClient((_) async {
          calls++;
          return komgaAccount();
        }),
        address: 'https://other.example',
      );
      await other.verify();
      await expectLater(other.download(book), throwsA(KomgaFailure.invalid));
      await expectLater(other.volumes(series), throwsA(KomgaFailure.invalid));
      expect(calls, 1);
    },
  );

  test(
    'uses local CBZ and EPUB limits and declines unsupported archives before GET',
    () async {
      final rows = [
        {...komgaBook, 'sizeBytes': (32 << 20) + 1},
        {
          ...komgaBook,
          'sizeBytes': (16 << 20) + 1,
          'media': {'status': 'READY', 'mediaType': 'application/epub+zip'},
        },
        {
          ...komgaBook,
          'media': {'status': 'READY', 'mediaType': 'application/pdf'},
        },
        {
          ...komgaBook,
          'media': {'status': 'ERROR', 'mediaType': 'application/zip'},
        },
      ];
      var calls = 0;
      final session = _session(
        MockClient(
          (_) async => ++calls == 1 ? komgaAccount() : komgaRows(rows),
        ),
      );
      await session.verify();
      final books = (await session.search(
        'Books',
        scope: KomgaSearch.books,
      )).items.cast<KomgaBook>();
      expect(books.map((b) => b.blocked), [
        KomgaFailure.tooLarge,
        KomgaFailure.tooLarge,
        KomgaFailure.unsupported,
        KomgaFailure.unsupported,
      ]);
      for (final book in books) {
        await expectLater(session.download(book), throwsA(book.blocked));
      }
      expect(calls, 2);
    },
  );

  test(
    'rejects malformed paging, redirects, login HTML and unsafe server errors',
    () async {
      for (final (result, failure) in [
        (http.Response('bad', 401), KomgaFailure.unauthorized),
        (http.Response('bad', 403), KomgaFailure.permission),
        (
          http.Response(
            'bad',
            302,
            headers: {'location': 'https://bad.example'},
          ),
          KomgaFailure.unavailable,
        ),
        (
          http.Response('bad', 200, headers: {'content-type': 'text/html'}),
          KomgaFailure.invalid,
        ),
        (
          http.Response(
            '{',
            200,
            headers: {'content-type': 'application/json'},
          ),
          KomgaFailure.invalid,
        ),
        (
          http.Response(
            '{}',
            200,
            headers: {
              'content-type': 'application/json',
              'content-encoding': 'gzip',
            },
          ),
          KomgaFailure.invalid,
        ),
        (komgaJson({'roles': null}), KomgaFailure.invalid),
        (komgaJson({'detail': 'x' * (1 << 20)}), KomgaFailure.tooLarge),
      ]) {
        var calls = 0;
        final session = _session(
          MockClient((_) async {
            calls++;
            return result;
          }),
        );
        await expectLater(session.verify(), throwsA(failure));
        expect(calls, 1);
      }
      final session = _session(
        MockClient((request) async {
          if (request.url.path.endsWith('/me')) return komgaAccount();
          if (request.url.path.contains('/series/')) {
            return komgaRows([komgaSeries], page: 1);
          }
          throw http.ClientException('$_key, $_address, private');
        }),
      );
      await session.verify();
      await expectLater(
        session.search('星见', scope: KomgaSearch.series),
        throwsA(KomgaFailure.invalid),
      );
      await expectLater(
        session.search('星见', scope: KomgaSearch.books),
        throwsA(KomgaFailure.unavailable),
      );
    },
  );

  test(
    'bounds even chunked responses and validates the selected file before the reader',
    () async {
      late http.StreamedResponse response;
      final session = _session(
        MockClient.streaming((request, _) async {
          if (request.url.path.endsWith('/file')) return response;
          final data = request.url.path.endsWith('/me')
              ? komgaAccount()
              : komgaRows([komgaBook]);
          return http.StreamedResponse(
            Stream.value(data.bodyBytes),
            200,
            headers: data.headers,
          );
        }),
      );
      final book = await _volume(session);
      for (final (length, chunks, mime, failure) in [
        (33 << 20, [_zip], 'application/zip', KomgaFailure.tooLarge),
        (10, [_zip], 'application/zip', KomgaFailure.changed),
        (
          null,
          [
            _zip,
            [1],
          ],
          'application/zip',
          KomgaFailure.changed,
        ),
        (
          null,
          [
            [80, 75, 3, 4],
          ],
          'application/zip',
          KomgaFailure.changed,
        ),
        (null, [_zip], 'application/epub+zip', KomgaFailure.invalid),
        (null, [_zip], 'text/html', KomgaFailure.invalid),
        (
          null,
          [
            [1, 2, 3, 4, 5, 6],
          ],
          'application/zip',
          KomgaFailure.invalid,
        ),
      ]) {
        response = http.StreamedResponse(
          Stream.fromIterable(chunks),
          200,
          contentLength: length,
          headers: {'content-type': mime},
        );
        await expectLater(session.download(book), throwsA(failure));
      }
      final progress = <double>[];
      response = http.StreamedResponse(
        Stream.fromIterable([_zip.sublist(0, 3), _zip.sublist(3)]),
        200,
        headers: {'content-type': 'application/octet-stream'},
      );
      expect(await session.download(book, progress: progress.add), _zip);
      expect(progress, [.5, 1]);
      for (final (status, failure) in [
        (302, KomgaFailure.unavailable),
        (404, KomgaFailure.changed),
        (403, KomgaFailure.permission),
      ]) {
        response = http.StreamedResponse(
          const Stream.empty(),
          status,
          headers: {'location': 'https://other.example/file'},
        );
        await expectLater(session.download(book), throwsA(failure));
      }
      await expectLater(
        session.search('星见', scope: KomgaSearch.series),
        throwsA(KomgaFailure.permission),
      );
    },
  );

  test(
    'cancel and close stop downloads, suppress late progress and invalidate the connection',
    () async {
      final stalled = Completer<http.Response>();
      final started = Completer<void>();
      final session = _session(
        MockClient((request) async {
          if (request.url.path.endsWith('/me')) return komgaAccount();
          if (request.url.path.endsWith('/list')) return komgaRows([komgaBook]);
          if (!started.isCompleted) started.complete();
          return stalled.future;
        }),
      );
      final progress = <double>[];
      final book = await _volume(session);
      final first = session.download(book, progress: progress.add);
      await started.future;
      session.cancel();
      await expectLater(first, throwsA(KomgaFailure.cancelled));
      final second = session.download(book, progress: progress.add);
      session.close();
      await expectLater(second, throwsA(KomgaFailure.cancelled));
      stalled.complete(
        http.Response.bytes(
          _zip,
          200,
          headers: {'content-type': 'application/zip'},
        ),
      );
      await Future<void>.delayed(Duration.zero);
      expect(progress, isEmpty);
      await expectLater(session.verify(), throwsA(KomgaFailure.cancelled));
    },
  );
}
