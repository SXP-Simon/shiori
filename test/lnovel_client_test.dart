import 'dart:async';
import 'dart:convert';
import 'dart:io' show HttpDate;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shiori/data/reading/lnovel_catalog.dart';
import 'package:shiori/data/reading/lnovel_client.dart';

Map<String, Object?> _book(int id, String name) => {
  'nid': id,
  'name': name,
  'authors': [
    {'position': 'author', 'name': '雪原'},
    {'position': 'illustrator', 'name': '海岸'},
  ],
  'labels': ['连载'],
  'updatedAt': '2026-02-04T01:23:45.000Z',
  'done': true,
  'isDeleted': false,
};

Uint8List _payload(Object data) => utf8.encode(
  jsonEncode({'ok': true, 'provider': 'bilinovel', 'data': data}),
);

void main() {
  final rows = [_book(10, '列车外传'), _book(20, '列车')];
  final bytes = _payload(rows);

  test(
    'local aliases and author search rank exact titles ahead of partial matches',
    () {
      final catalog = LNovelCatalog.decode(
        _payload([
          ...rows,
          _book(30, 'Ｒｅ：星空'),
          _book(40, '白夜')..remove('authors'),
        ]),
      );
      expect(catalog.suggestedQuery(['Train', '车', '列车']), '列车');
      expect(catalog.suggestedQuery(['Unknown', '星空']), '星空');
      expect(catalog.suggestedQuery(['Something else']), 'Something else');
      expect(catalog.search(' 列 车 ').map((b) => b.id), [20, 10]);
      expect(catalog.search('RE: 星空').single.name, 'Ｒｅ：星空');
      expect(catalog.search('雪原'), hasLength(3));
      expect(catalog.search('海岸'), isEmpty);
      expect(catalog.search('白夜').single.authors, isEmpty);
      expect(catalog.search('列车').first.completed, isFalse);
      expect(
        catalog.search('列车').first.updatedAt,
        DateTime.utc(2026, 2, 4, 1, 23, 45),
      );
      expect(catalog.search(''), isEmpty);
      expect(catalog.search('!?'), isEmpty);
      expect(catalog.search('x' * 10000), isEmpty);
    },
  );

  test(
    'only an explicit, unambiguous series name suggests a shorter query',
    () {
      final books = [
        _book(1, '星海物语'),
        _book(2, '星海物语 外传'),
        _book(3, '北风列车'),
        _book(4, '夜航'),
      ];
      final catalog = LNovelCatalog.decode(_payload(books));
      for (final title in [
        '星海物語系列',
        '“星海物语”与旅人',
        '「星海物语」第一卷',
        '『星海物語』下',
        '《星海物语》序',
      ]) {
        expect(catalog.shorterQuery(['Night', title, '另一译名系列']), '星海物语');
      }
      for (final title in [
        '星海物语 第三卷',
        '星海物语之旅',
        '星海物语系列外传',
        '《星海物语」序',
        '夜航系列',
      ]) {
        expect(catalog.shorterQuery([title]), isNull);
      }
      expect(catalog.shorterQuery(['星海物语系列', '《北风列车》上']), isNull);
      final editions = LNovelCatalog.decode(
        _payload([...books, _book(5, '星海物語')]),
      );
      expect(editions.shorterQuery(['星海物语系列']), isNull);
      final partial = LNovelCatalog.decode(_payload(books.skip(1).toList()));
      expect(partial.shorterQuery(['星海物语系列']), isNull);
    },
  );

  test('Han variants match titles, aliases and only the credited authors', () {
    final catalog = LNovelCatalog.decode(
      _payload([
        _book(1, '星海物语 外传'),
        _book(2, '星海物語 外傳'),
        _book(3, '星海物语'),
        {
          ..._book(4, '北风'),
          'authors': [
            {'position': 'author', 'name': '長月'},
            {'position': 'illustrator', 'name': '星海'},
          ],
        },
      ]),
    );
    expect(catalog.suggestedQuery(['Night sky', '星海', '星海物語']), '星海物語');
    expect(catalog.search('星海物語').map((b) => b.id), [3, 2, 1]);
    expect(catalog.search('星海物语').map((b) => b.id), [3, 1, 2]);
    expect(catalog.search('星海物語　外傳').first.name, '星海物語 外傳');
    expect(catalog.search('长月').single.authors, ['長月']);
    expect(catalog.search('星海').map((b) => b.id), [1, 2, 3]);
  });

  test(
    'author queries fold Traditional/Simplified and full-width text and rank exact spellings first',
    () {
      final catalog = LNovelCatalog.decode(
        _payload([
          {
            ..._book(1, '甲书'),
            'authors': [
              {'position': 'author', 'name': '發原'},
            ],
          },
          {
            ..._book(2, '乙书'),
            'authors': [
              {'position': 'author', 'name': '发原'},
            ],
          },
          {
            ..._book(3, '丙书'),
            'authors': [
              {'position': 'author', 'name': '發原 太郎'},
            ],
          },
          {
            ..._book(4, '丁书'),
            'authors': [
              {'position': 'author', 'name': '高橋・澤村'},
              {'position': 'illustrator', 'name': '東野'},
            ],
          },
          {
            ..._book(5, '戊书'),
            'authors': [
              {'position': 'author', 'name': 'ＡＢＣ　Ｋｕｒｏ'},
            ],
          },
        ]),
      );
      expect(catalog.search('發原').map((b) => b.id), [1, 2, 3]);
      expect(catalog.search('发原').map((b) => b.id), [2, 1, 3]);
      expect(catalog.search('高桥').single.id, 4);
      expect(catalog.search('泽村').single.id, 4);
      expect(catalog.search('东野'), isEmpty);
      expect(catalog.search('abc kuro').single.id, 5);
      expect(catalog.search('ＡＢＣ').single.id, 5);
      expect(catalog.search('発原'), isEmpty);
    },
  );

  test(
    'an exact spelling ranks first and all folded spellings remain searchable',
    () {
      final catalog = LNovelCatalog.decode(
        _payload([_book(1, '發'), _book(2, '髮'), _book(3, '发')]),
      );
      for (final name in ['發', '髮', '发']) {
        expect(catalog.search(name), hasLength(3));
        expect(catalog.search(name).first.name, name);
      }
    },
  );

  test(
    'skips hidden, deleted, unsafe and duplicate rows without promoting an alias to an ID',
    () {
      final catalog = LNovelCatalog.decode(
        _payload([
          null,
          {'nid': 1},
          _book(-2, '列车'),
          _book(0x80000000, '列车'),
          _book(3, '列车')..['nid'] = '3',
          _book(4, '列车')..['isDeleted'] = true,
          _book(5, '列车')..remove('isDeleted'),
          _book(6, '列车')..['labels'] = ['限制級'],
          _book(7, '列车Ｒ－１８'),
          _book(8, '列车')..['nsfw'] = true,
          _book(9, '列车')..['labels'] = [false],
          _book(10, '列车')..['isAdult'] = true,
          _book(11, '列车')..['labels'] = ['完结'],
          _book(11, '列车重复'),
          _book(12, '列车')..['labels'] = [],
        ]),
      );
      final results = catalog.search('列车');
      expect(results.map((b) => b.id), [11, 12]);
      expect(results.map((b) => b.completed), [true, null]);
    },
  );

  test(
    'volume links use only confirmed book and volume IDs in source order',
    () {
      final data = _book(20, '列车')
        ..['volumes'] = [
          {
            'nid': 20,
            'vid': 45,
            'title': '列车 1',
            'url': 'https://example.org/',
          },
          {'nid': 20, 'vid': 45, 'title': '列车 重复项'},
          {'nid': 20, 'vid': 15, 'title': '列车 1'},
          {'nid': 20, 'vid': 72, 'volume': '番外'},
          {'nid': 10, 'vid': 99, 'title': '错书'},
          {'nid': 20, 'vid': '../88', 'title': '错误 ID'},
          {'nid': 20, 'vid': 0, 'title': '错误 ID'},
          {'nid': 20, 'vid': 3, 'title': '隐藏', 'isDeleted': true},
          {'nid': 20, 'vid': 4, 'title': 'R18 附录'},
          {
            'nid': 20,
            'vid': 5,
            'title': '附录',
            'labels': ['18禁'],
          },
          {'nid': 20, 'vid': 6, 'title': ''},
        ];
      final result = LNovelDetails.decode(_payload(data), 20);
      expect(
        result.url.toString(),
        'https://lnovel.animes.garden/bili/novel/20',
      );
      expect(result.volumes.map((v) => v.id), [45, 15, 72]);
      expect(result.volumes.map((v) => v.name), ['列车 1', '列车 1', '番外']);
      expect(result.volumes.map((v) => v.url.toString()), [
        for (final id in [45, 15, 72])
          'https://www.linovelib.com/novel/20/vol_$id.html',
      ]);
      expect(
        () => LNovelDetails.decode(_payload(data), 10),
        throwsA(LNovelFailure.invalidResponse),
      );
      data['volumes'] = [
        {'nid': 50, 'vid': 11, 'title': '错书'},
      ];
      expect(
        () => LNovelDetails.decode(_payload(data), 20),
        throwsA(LNovelFailure.unavailable),
      );
      data['isDeleted'] = true;
      expect(
        () => LNovelDetails.decode(_payload(data), 20),
        throwsA(LNovelFailure.unavailable),
      );
    },
  );

  test('broken envelopes and empty directories stay distinct', () {
    for (final invalid in [
      Uint8List.fromList([0xff]),
      utf8.encode('<html>Maintenance</html>'),
      utf8.encode('{"ok":false,"provider":"bilinovel","data":[]}'),
      utf8.encode('{"ok":true,"provider":"other","data":[]}'),
      _payload({}),
      _payload([
        {'wrong': true},
      ]),
    ]) {
      expect(
        () => LNovelCatalog.decode(invalid),
        throwsA(LNovelFailure.invalidResponse),
      );
    }
    expect(LNovelCatalog.decode(_payload([])).search('书'), isEmpty);
  });

  test(
    'only asks for a shared directory, then the chosen book, without credentials or queries',
    () async {
      final requests = <http.Request>[];
      final service = LNovelClient(
        clientFactory: () => MockClient((request) async {
          requests.add(request);
          return http.Response.bytes(
            requests.length == 1
                ? bytes
                : _payload({...rows.last, 'volumes': []}),
            200,
          );
        }),
      );
      final first = service.catalog();
      expect(service.catalog(refresh: true), same(first));
      final catalog = await first;
      final selected = catalog.search('列车').first;
      expect(requests, hasLength(1));
      final details = await service.details(selected);
      expect(details.volumes, isEmpty);
      expect(requests.map((r) => r.url.toString()), [
        'https://lnovel.animes.garden/api/bili/novels',
        'https://lnovel.animes.garden/api/bili/novel/20',
      ]);
      for (final r in requests) {
        expect(r.method, 'GET');
        expect(r.followRedirects, isFalse);
        expect(r.bodyBytes, isEmpty);
        expect(r.headers.keys.map((v) => v.toLowerCase()).toSet(), {
          'accept',
          'user-agent',
        });
      }
    },
  );

  test(
    'an unchanged directory renews the parsed snapshot, never a volume',
    () async {
      var now = DateTime.utc(2026, 8);
      final sent = <String?>[];
      final service = LNovelClient(
        now: () => now,
        clientFactory: () => MockClient((r) async {
          sent.add(r.headers['if-none-match']);
          return switch (sent.length) {
            1 => http.Response.bytes(bytes, 200, headers: {'etag': 'W/"a"'}),
            // The directory actually returns a strong tag on 304.
            2 => http.Response('', 304, headers: {'etag': '"a"'}),
            3 => http.Response('', 304),
            4 => http.Response.bytes(
              _payload({...rows.last, 'volumes': []}),
              200,
            ),
            _ => http.Response.bytes(_payload([_book(30, '雪夜')]), 200),
          };
        }),
      );
      final first = await service.catalog();
      now = now.add(const Duration(days: 1));
      final check = service.catalog();
      expect(service.catalog(refresh: true), same(check));
      expect(await check, same(first));
      now = now.add(const Duration(hours: 23));
      expect(await service.catalog(), same(first));
      expect(sent, hasLength(2));
      expect(await service.catalog(refresh: true), same(first));
      await service.details(first.search('列车').first);
      final changed = await service.catalog(refresh: true);
      expect(changed.search('雪夜').single.id, 30);
      await service.catalog(refresh: true);
      expect(sent, [null, 'W/"a"', 'W/"a"', null, 'W/"a"', null]);
    },
  );

  test(
    'only validators from successfully decoded directories can renew a snapshot',
    () async {
      final sent = <String?>[];
      final service = LNovelClient(
        clientFactory: () => MockClient((r) async {
          sent.add(r.headers['if-none-match']);
          return switch (sent.length) {
            1 => http.Response('', 304),
            2 => http.Response.bytes(
              bytes,
              200,
              headers: {'etag': 'not quoted'},
            ),
            3 => http.Response.bytes(bytes, 200, headers: {'etag': '"a"'}),
            4 => http.Response('broken', 200, headers: {'etag': '"b"'}),
            5 => http.Response('', 304, headers: {'etag': '"other"'}),
            6 => http.Response('', 304, headers: {'etag': 'W/W/"a"'}),
            _ => http.Response('', 304),
          };
        }),
      );
      await expectLater(service.catalog(), throwsA(LNovelFailure.network));
      await service.catalog();
      final good = await service.catalog(refresh: true);
      await expectLater(
        service.catalog(refresh: true),
        throwsA(LNovelFailure.invalidResponse),
      );
      await expectLater(
        service.catalog(refresh: true),
        throwsA(LNovelFailure.network),
      );
      await expectLater(
        service.catalog(refresh: true),
        throwsA(LNovelFailure.network),
      );
      expect(await service.catalog(refresh: true), same(good));
      await expectLater(
        service.details(good.search('列车').first),
        throwsA(LNovelFailure.network),
      );
      expect(sent, [null, null, null, '"a"', '"a"', '"a"', '"a"', null]);
    },
  );

  test(
    'cache expires after one day, refresh failure preserves a fresh snapshot',
    () async {
      var now = DateTime.utc(2026, 5, 14);
      var hits = 0;
      final service = LNovelClient(
        now: () => now,
        clientFactory: () => MockClient((_) async {
          ++hits;
          return http.Response.bytes(bytes, hits == 2 ? 502 : 200);
        }),
      );
      final first = await service.catalog();
      now = now.add(const Duration(hours: 23));
      await expectLater(
        service.catalog(refresh: true),
        throwsA(LNovelFailure.network),
      );
      expect(await service.catalog(), same(first));
      now = now.add(const Duration(hours: 1));
      final next = await service.catalog();
      expect(next, isNot(same(first)));
      expect(await service.catalog(refresh: true), isNot(same(next)));
      expect(hits, 4);
    },
  );

  test(
    'honors Retry-After across requests and never retries automatically',
    () async {
      final start = DateTime.utc(2026, 5, 14);
      for (final (retry, seconds) in [
        ('17', 17),
        (HttpDate.format(start.add(const Duration(seconds: 23))), 23),
        ('bad', 60),
      ]) {
        var now = start;
        var hits = 0;
        final service = LNovelClient(
          now: () => now,
          clientFactory: () => MockClient((_) async {
            if (++hits == 1) {
              return http.Response('', 429, headers: {'retry-after': retry});
            }
            return http.Response.bytes(bytes, 200);
          }),
        );
        await expectLater(service.catalog(), throwsA(LNovelFailure.limited));
        now = now.add(Duration(seconds: seconds - 1));
        expect(service.retryWindow, (
          until: start.add(Duration(seconds: seconds)),
          delay: const Duration(seconds: 1),
        ));
        await expectLater(
          service.details(LNovelCatalog.decode(bytes).search('列车').first),
          throwsA(LNovelFailure.limited),
        );
        expect(hits, 1);
        now = now.add(const Duration(seconds: 1));
        expect(service.retryWindow, isNull);
        await service.catalog();
        expect(hits, 2);
      }
    },
  );

  test(
    'refuses redirection, overlarge streams and malformed replies',
    () async {
      for (final (response, error) in [
        (
          http.StreamedResponse(
            const Stream.empty(),
            302,
            headers: {'location': 'https://example.org'},
          ),
          LNovelFailure.network,
        ),
        (
          http.StreamedResponse(
            const Stream.empty(),
            200,
            contentLength: 5 << 20,
          ),
          LNovelFailure.invalidResponse,
        ),
        (
          http.StreamedResponse(
            Stream.fromIterable([
              Uint8List(4 << 20),
              [1],
            ]),
            200,
          ),
          LNovelFailure.invalidResponse,
        ),
        (
          http.StreamedResponse(Stream.value(utf8.encode('invalid')), 200),
          LNovelFailure.invalidResponse,
        ),
      ]) {
        final service = LNovelClient(
          clientFactory: () => MockClient.streaming((_, _) async => response),
        );
        await expectLater(service.catalog(), throwsA(error));
      }
    },
  );
}
