import 'dart:async';
import 'dart:convert';
import 'dart:io' show HttpDate;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shiori/data/reading/mangadex.dart';

const _id = '00000000-0000-4000-8000-000000000001';
const _chapterId = '00000000-0000-4000-8000-000000000002';
const _viewer = 'https://mangaplus.shueisha.co.jp/viewer/1234';

Map<String, Object?> _title(
  String name, {
  Map<String, Object?> attrs = const {},
}) => {
  'id': _id,
  'type': 'manga',
  'attributes': {
    'state': 'published',
    'title': {'ja-ro': name},
    'contentRating': 'safe',
    ...attrs,
  },
};

Map<String, Object?> _chapter({
  Map<String, Object?> attrs = const {},
  String manga = _id,
}) => {
  'id': _chapterId,
  'type': 'chapter',
  'attributes': {
    'isUnavailable': false,
    'translatedLanguage': 'zh-hk',
    'volume': '2',
    'chapter': '3.5',
    'pages': 24,
    'readableAt': '2023-02-01T00:00:00+00:00',
    ...attrs,
  },
  'relationships': [
    {'type': 'manga', 'id': manga},
    for (final name in ['A', 'B'])
      {
        'type': 'scanlation_group',
        'attributes': {'name': name},
      },
  ],
};

http.Response _page(
  List<Object?> data, {
  int limit = 20,
  int offset = 0,
  int? total,
}) => http.Response.bytes(
  utf8.encode(
    jsonEncode({
      'result': 'ok',
      'response': 'collection',
      'data': data,
      'offset': offset,
      'limit': limit,
      'total': total ?? data.length,
    }),
  ),
  200,
);

MangaDexClient _client(MockClientHandler handler) {
  final client = MangaDexClient(client: MockClient(handler));
  addTearDown(client.close);
  return client;
}

Matcher _fails(MangaDexIssue issue) =>
    throwsA(isA<MangaDexFailure>().having((e) => e.issue, 'issue', issue));

void main() {
  test(
    'search sends only the chosen title and no tracker credentials',
    () async {
      final requests = <http.Request>[];
      final client = _client((request) async {
        requests.add(request);
        return _page([], offset: 20, total: 43);
      });
      expect(requests, isEmpty);
      final page = await client.search(
        ' 星 & Moon #1? ',
        aniListId: 23,
        malId: 54,
        offset: 20,
      );
      final request = requests.single;
      expect(request.method, 'GET');
      expect(request.url.origin, 'https://api.mangadex.org');
      expect(request.url.path, '/manga');
      expect(request.url.queryParameters, {
        'title': '星 & Moon #1?',
        'contentRating[]': 'safe',
        'includes[]': 'author',
        'offset': '20',
        'limit': '20',
      });
      expect(request.body, isEmpty);
      expect(request.headers['User-Agent'], contains('Shiori'));
      expect(request.headers['Authorization'], isNull);
      expect(request.headers['Cookie'], isNull);
      expect(request.followRedirects, isFalse);
      expect(request.maxRedirects, 0);
      expect(page.nextOffset, 40);
    },
  );

  test(
    'ranks IDs locally, filters conflicts and unknown safety metadata',
    () async {
      final client = _client(
        (_) async => _page([
          _title('Other 1'),
          _title('Other 2'),
          _title(
            'Color',
            attrs: {
              'links': {'mal': '45'},
            },
          ),
          _title(
            'Different work',
            attrs: {
              'links': {'al': '30', 'mal': '45'},
            },
          ),
          _title(
            'Different edition',
            attrs: {
              'links': {'al': '29', 'mal': '46'},
            },
          ),
          {
            ..._title(
              'Series',
              attrs: {
                'links': {'al': '29', 'mal': '45'},
                'year': 2024,
                'availableTranslatedLanguages': [
                  'zh',
                  null,
                  'zh-hk',
                  'en',
                  'foo',
                ],
                'altTitles': [
                  {'zh-hk': '書'},
                  {'zh': '书'},
                  {'en': 'Book'},
                ],
              },
            ),
            'relationships': [
              {
                'type': 'author',
                'attributes': {'name': 'Author'},
              },
            ],
          },
          for (final rating in [null, 'pornographic', 'suggestive', 'unknown'])
            _title('Filtered', attrs: {'contentRating': rating}),
          _title('Unlisted', attrs: {'state': 'draft'}),
          {..._title('Tail'), 'id': '$_id/../wrong'},
          {..._title('Wrong type'), 'type': 'chapter'},
          _title(''),
          null,
        ]),
      );
      final page = await client.search('Book', aniListId: 29, malId: 45);
      expect(page.items.map((t) => t.name), [
        'Series',
        'Color',
        'Other 1',
        'Other 2',
      ]);
      final title = page.items.first;
      expect(title.url, 'https://mangadex.org/title/$_id');
      expect(title.match, MangaDexMatch.aniList);
      expect(page.items[1].match, MangaDexMatch.mal);
      expect(page.items.last.match, MangaDexMatch.unverified);
      expect(title.chineseName, '书');
      expect(title.englishName, 'Book');
      expect(title.authors, 'Author');
      expect(title.year, 2024);
      expect(title.languages, {
        MangaDexLanguage.simplified,
        MangaDexLanguage.traditional,
        MangaDexLanguage.english,
      });
    },
  );

  test('English publisher links require a canonical series path', () async {
    const viz = 'https://www.viz.com/vizmanga/chapters/';
    const plus = 'https://mangaplus.shueisha.co.jp/titles/';
    const up = 'https://global.manga-up.com/manga/';
    final links = [
      '${viz}frieren-the-journeys-end',
      '${plus}100056',
      '${up}149',
      'http://global.manga-up.com/manga/1',
      'https://global.manga-up.com.example.org/manga/149',
      'https://www.viz.com@other.example/vizmanga/chapters/title',
      '${viz}redirect/path',
      '${viz}a%2fb',
      '${viz}title?token=no',
      '${viz}title#part',
      '${viz}a\nb',
      '${plus}100056\n',
      '${plus}001',
      '${up}0',
      '${up}1/../2',
      'https://mangaplus.shueisha.co.jp/viewer/1234',
      42,
      null,
    ];
    final client = _client(
      (request) async => _page([
        for (final link in links)
          _title(
            'Edition',
            attrs: {
              'links': {'engtl': link},
            },
          ),
      ]),
    );
    final result = await client.search('Edition');
    expect(result.items.map((item) => item.englishPublisher), [
      (name: 'VIZ Manga', url: links[0]),
      (name: 'MANGA Plus', url: links[1]),
      (name: 'Manga UP!', url: links[2]),
      ...List.filled(links.length - 3, null),
    ]);
  });

  test(
    'English volume listings accept only the publisher series slug',
    () async {
      final links = [
        'https://yenpress.com/series/delicious-in-dungeon',
        'https://kodansha.us/series/blue-lock/',
        'https://j-novel.club/series/the-faraway-paladin-manga',
        'https://sevenseasentertainment.com/series/my-senpai-is-annoying/',
        'https://yenpress.com/titles/123-book',
        'https://j-novel.club/series/',
        'https://j-novel.club/series/book?token=x',
        'https://kodansha.us/series/book//',
        'https://sevenseasentertainment.com/series/../books',
        'https://yenpress.com/series/file%2Fbook',
        'https://kodansha.us/series/book/chapter',
        'https://j-novel.club.example.org/series/book',
        'https://yenpress.com/series/book#chapter',
      ];
      final client = _client(
        (request) async => _page([
          for (final link in links)
            _title(
              'Edition',
              attrs: {
                'links': {'engtl': link},
              },
            ),
        ]),
      );
      final result = await client.search('Edition');
      expect(result.items.map((item) => item.englishPublisher), [
        (name: 'Yen Press', url: links[0]),
        (name: 'Kodansha', url: links[1]),
        (name: 'J-Novel Club', url: links[2]),
        (name: 'Seven Seas', url: links[3]),
        ...List.filled(links.length - 4, null),
      ]);
    },
  );

  test(
    'webcomic links allow only series and a sole WEBTOON title ID',
    () async {
      const series = 'https://tapas.io/series/solo-leveling-ragnarok';
      const list = 'https://www.webtoons.com/en/action/omniscient-reader/list';
      final links = [
        '$series/info',
        '$list?title_no=2154',
        '$series/info?token=x',
        '$series/info/1',
        '$series/../info',
        'https://tapas.io/episode/123456',
        'https://tapas.io.example.org/series/test/info',
        '$list?title_no=1&episode_no=1',
        '$list?title_no=1&title_no=2',
        '$list?title_no=1#reader',
        '$list?title_no=01',
        '$list?title_no=1%26x',
        '$list?title_no=0',
        '$list?title_no=1234567890',
        '$list/1',
        'https://www.webtoons.com/en/../demo/list?title_no=1',
        'https://www.webtoons.com/en/a/b%2Fc/list?title_no=1',
        'https://www.webtoons.com/zh-hant/action/demo/list?title_no=1',
      ];
      final client = _client(
        (request) async => _page([
          for (final link in links)
            _title(
              'Edition',
              attrs: {
                'links': {'engtl': link},
              },
            ),
        ]),
      );
      final result = await client.search('Edition');
      expect(result.items.map((item) => item.englishPublisher), [
        (name: 'Tapas', url: links.first),
        (name: 'WEBTOON', url: links[1]),
        ...List.filled(links.length - 2, null),
      ]);
    },
  );

  test(
    'only Chinese originals with exact series links offer Simplified Chinese',
    () async {
      const qq = 'https://ac.qq.com/Comic/comicInfo/id/646279';
      const topic = 'https://www.kuaikanmanhua.com/web/topic/1329';
      const comic = 'https://manga.bilibili.com/m/detail/mc25940';
      final links = [
        qq,
        'http://ac.qq.com/Comic/ComicInfo/id/646279',
        topic,
        '$topic/',
        comic,
        'https://manga.bilibili.com/detail/mc25940',
        '$qq/1',
        '$qq?from=x',
        '$topic/#info',
        '$topic%2f../1',
        '$comic/1',
        '$comic\n',
        'https://ac.qq.com.evil.example/Comic/comicInfo/id/646279',
        'https://ac.qq.com/Comic/ComicInfo/id/01',
        'https://www.kuaikanmanhua.com@other.example/web/topic/1329',
        'https://manga.bilibili.com/detail/mc1234567890',
        'https://manga.bilibili.com/mc25940/1',
        'https://manga.bilibili.com/m/detail/mc0',
      ];
      final client = _client(
        (request) async => _page([
          for (final (language, link) in [
            for (final url in links) ('zh', url),
            ('ja', qq),
            ('zh-hk', comic),
          ])
            _title(
              'Edition',
              attrs: {
                'originalLanguage': language,
                'links': {'raw': link},
              },
            ),
        ]),
      );
      final result = await client.search('Edition');
      expect(result.items.map((t) => t.simplifiedPublisher), [
        for (var i = 0; i < 2; i++) (name: '腾讯动漫', url: qq),
        for (var i = 0; i < 2; i++) (name: '快看漫画', url: '$topic/'),
        for (var i = 0; i < 2; i++) (name: '哔哩哔哩漫画', url: comic),
        ...List.filled(links.length - 4, null),
      ]);
    },
  );

  test('only Japanese originals link to known Japanese series pages', () async {
    const comic = 'https://comic-walker.com/detail/KC_000393_S';
    const up = 'https://www.manga-up.com/titles/1026';
    final links = [
      comic,
      '$comic?episodeType=first',
      up,
      '$up/',
      '$comic?episodeType=first&tracking=x',
      '$comic/episodes/123',
      'https://comic-walker.com/detail/KC_1_S',
      'https://comic-walker.com/contents/detail/KDCW123/',
      'https://www.manga-up.com.example.org/titles/1',
      'https://www.manga-up.com@other.org/titles/2',
      'https://www.manga-up.com/titles/0123',
      '$up%2freader',
      '$up#page',
      '$up/../1',
      '$up\n',
      '$up?session=x',
      1026,
      null,
    ];
    final client = _client(
      (request) async => _page([
        for (final raw in links)
          _title(
            'Edition',
            attrs: {
              'originalLanguage': 'ja',
              'links': {'raw': raw},
            },
          ),
        for (final language in ['en', null])
          _title(
            'Edition',
            attrs: {
              'originalLanguage': language,
              'links': {'raw': up},
            },
          ),
      ]),
    );
    final page = await client.search('Edition');
    expect(page.items.map((item) => item.japanesePublisher), [
      for (var i = 0; i < 2; i++) (name: 'ComicWalker', url: comic),
      for (var i = 0; i < 2; i++) (name: 'Manga UP!', url: up),
      ...List.filled(links.length - 2, null),
    ]);
  });

  test('series keys never introduce a host, credentials or query', () async {
    final keys = [
      'series/206645',
      'series/260459/list',
      'series/56105/list/',
      'series/1/',
      'series/0',
      'series/01',
      'series/11111111111',
      'series/1/list?token=private',
      'series/1/list#page',
      'series/1%2flist',
      'series/1/../2',
      'series/1\n',
      'https://bookwalker.jp/series/1/',
      '//example.org/series/1',
      2,
      null,
    ];
    final client = _client(
      (request) async => _page([
        for (final key in keys)
          _title(
            'Edition',
            attrs: {
              'links': {'bw': key},
            },
          ),
      ]),
    );
    final page = await client.search('Edition');
    expect(page.items.map((item) => item.japaneseVolumesUrl), [
      for (final id in [206645, 260459, 56105, 1])
        'https://bookwalker.jp/series/$id/list/',
      ...List.filled(keys.length - 4, null),
    ]);
  });

  test(
    'chapter feed keeps variants, fractions, credits and publisher rows',
    () async {
      final client = _client((request) async {
        expect(request.url.path, '/manga/$_id/feed');
        expect(request.url.queryParameters, {
          'translatedLanguage[]': 'zh-hk',
          'contentRating[]': 'safe',
          'order[volume]': 'desc',
          'order[chapter]': 'desc',
          'includes[]': 'scanlation_group',
          'offset': '50',
          'limit': '50',
        });
        return _page(
          [
            _chapter(),
            {
              ..._chapter(attrs: {'pages': 0, 'externalUrl': _viewer}),
              'id': _id,
            },
            _chapter(manga: _chapterId),
            _chapter(attrs: {'translatedLanguage': 'zh'}),
            _chapter(attrs: {'isUnavailable': true}),
            _chapter(attrs: {'isUnavailable': null}),
            _chapter(attrs: {'pages': 0}),
            _chapter(attrs: {'readableAt': '2999-01-01T00:00:00Z'}),
            _chapter(attrs: {'readableAt': null}),
            _chapter(attrs: {'publishAt': '2999-01-01T00:00:00Z'}),
            {
              ..._chapter(),
              'relationships': [
                {'type': 'manga', 'id': _id},
                {'type': 'manga', 'id': _chapterId},
              ],
            },
            {..._chapter(), 'id': '$_chapterId?url=x'},
            {..._chapter(), 'relationships': []},
          ],
          offset: 50,
          limit: 50,
          total: 101,
        );
      });
      final page = await client.chapters(
        _id,
        language: MangaDexLanguage.traditional,
        newestFirst: true,
        offset: 50,
      );
      expect(page.nextOffset, 100);
      expect(page.items, hasLength(2));
      final first = page.items.first;
      expect(first.id, _chapterId);
      expect(first.number, '3.5');
      expect(first.volume, '2');
      expect(first.groups, 'A · B');
      expect(first.url, 'https://mangadex.org/chapter/$_chapterId');
      expect(first.mangaPlus, isFalse);
      expect(page.items.last.url, _viewer);
      expect(page.items.last.mangaPlus, isTrue);
    },
  );

  test(
    'a single combined feed keeps both Chinese variants of the same chapter',
    () async {
      final requests = <Uri>[];
      final client = _client((request) async {
        requests.add(request.url);
        return _page(
          [
            _chapter(),
            {
              ..._chapter(attrs: {'translatedLanguage': 'zh'}),
              'id': _id,
            },
            for (final language in ['en', 'zh-cn', 'zh-hant', null])
              _chapter(attrs: {'translatedLanguage': language}),
          ],
          limit: 50,
          total: 51,
        );
      });
      final page = await client.chapters(
        _id,
        language: MangaDexLanguage.chinese,
      );
      expect(requests.single.queryParametersAll['translatedLanguage[]'], [
        'zh',
        'zh-hk',
      ]);
      expect(requests.single.queryParameters['contentRating[]'], 'safe');
      expect(page.nextOffset, 50);
      expect(page.items.map((row) => row.language), [
        MangaDexLanguage.traditional,
        MangaDexLanguage.simplified,
      ]);
      expect(page.items.map((row) => row.number), ['3.5', '3.5']);
      expect(page.items.map((row) => row.groups), ['A · B', 'A · B']);
    },
  );

  test(
    'chapter lookup stays within one edition, language and exact label',
    () async {
      final requests = <Uri>[];
      final client = _client((request) async {
        requests.add(request.url);
        return _page(
          [
            _chapter(),
            {
              ..._chapter(attrs: {'translatedLanguage': 'zh'}),
              'id': _id,
            },
            _chapter(manga: _chapterId),
            for (final number in ['3', '3.50', '3.5b', null])
              _chapter(attrs: {'chapter': number}),
            _chapter(attrs: {'translatedLanguage': 'ja'}),
            _chapter(attrs: {'externalUrl': 'https://example.org'}),
            _chapter(attrs: {'isUnavailable': true}),
          ],
          limit: 50,
          offset: 50,
          total: 103,
        );
      });
      final page = await client.chapters(
        _id,
        language: MangaDexLanguage.chinese,
        chapter: ' 3.5 ',
        offset: 50,
      );
      final uri = requests.single;
      expect(uri.path, '/chapter');
      expect(uri.queryParametersAll, {
        'manga': [_id],
        'chapter': ['3.5'],
        'translatedLanguage[]': ['zh', 'zh-hk'],
        'contentRating[]': ['safe'],
        'includes[]': ['scanlation_group'],
        'order[volume]': ['asc'],
        'order[chapter]': ['asc'],
        'limit': ['50'],
        'offset': ['50'],
      });
      expect(page.items.map((item) => item.id), [_chapterId, _id]);
      expect(page.nextOffset, 100);
    },
  );

  test(
    'lookup accepts chapter zero and suffixes without sending arbitrary input',
    () async {
      final numbers = <String?>[];
      final client = _client((request) async {
        numbers.add(request.url.queryParameters['chapter']);
        return _page([], limit: 50);
      });
      for (final number in [
        '',
        '01',
        '-1',
        '12 .5',
        '1.',
        '1.2.3',
        '12abc',
        '1&foo=1',
        '1/2',
        '123456789',
        'https://bgm.tv',
        'access_token=foo',
      ]) {
        await expectLater(
          client.chapters(
            _id,
            language: MangaDexLanguage.english,
            chapter: number,
          ),
          _fails(MangaDexIssue.query),
        );
      }
      expect(numbers, isEmpty);
      for (final number in ['0', '12A', '1.20', '12345.6z']) {
        await client.chapters(
          _id,
          language: MangaDexLanguage.english,
          chapter: number,
        );
      }
      expect(numbers, ['0', '12a', '1.20', '12345.6z']);
    },
  );

  test('rejects arbitrary and lookalike external destinations', () async {
    final client = _client(
      (_) async => _page(
        [
          for (final url in [
            'http://mangaplus.shueisha.co.jp/viewer/1234',
            'https://mangaplus.shueisha.co.jp.evil.test/viewer/1234',
            'https://mangaplus.shueisha.co.jp@evil.test/viewer/1234',
            'https://mangaplus.shueisha.co.jp/viewer/%2e%2e',
            'https://example.test',
            'javascript:void(0)',
            'file:///secret',
            '$_viewer?token=value',
            '$_viewer#fragment',
            '$_viewer/../other',
            '$_viewer\n',
            24,
          ])
            _chapter(attrs: {'externalUrl': url}),
        ],
        limit: 50,
        offset: 9950,
        total: 10025,
      ),
    );
    final page = await client.chapters(
      _id,
      language: MangaDexLanguage.traditional,
      offset: 9950,
    );
    expect(page.items, isEmpty);
    expect(page.nextOffset, isNull);
  });

  test('invalid inputs never reach the network', () async {
    final client = _client((_) async => fail('unexpected request'));
    for (final query in [
      ' ',
      'a' * 161,
      'https://anilist.co/manga/42',
      'bgm.tv/subject/88',
      'shiori://bangumi/subject/12',
      'https://outside.test/secret',
      'access_token=fixture-secret',
      'Bearer fixture-secret',
      'access_token%253Dfixture-secret',
    ]) {
      await expectLater(client.search(query), _fails(MangaDexIssue.query));
    }
    await expectLater(
      client.search('A', offset: -1),
      _fails(MangaDexIssue.invalid),
    );
    await expectLater(
      client.search('A', offset: 9981),
      _fails(MangaDexIssue.invalid),
    );
    await expectLater(
      client.chapters('../$_id', language: MangaDexLanguage.english),
      _fails(MangaDexIssue.invalid),
    );
  });

  test(
    'refuses redirects, malformed collections and oversized streams',
    () async {
      for (final response in [
        http.Response('not json', 200),
        _page([], offset: 5),
        _page([], limit: 100),
        _page(List.filled(21, null)),
        _page([], total: -1),
      ]) {
        final client = _client((_) async => response);
        await expectLater(client.search('A'), _fails(MangaDexIssue.invalid));
      }
      final redirect = _client(
        (_) async => http.Response(
          '',
          302,
          headers: {'Location': 'https://example.test'},
        ),
      );
      await expectLater(
        redirect.search('A'),
        _fails(MangaDexIssue.unavailable),
      );
      final large = MangaDexClient(
        client: MockClient.streaming(
          (_, _) async => http.StreamedResponse(
            Stream.fromIterable([
              Uint8List(1 << 21),
              [1],
            ]),
            200,
          ),
        ),
      );
      addTearDown(large.close);
      await expectLater(large.search('A'), _fails(MangaDexIssue.invalid));
    },
  );

  test(
    'a rate limit blocks repeated requests without automatic retries',
    () async {
      var calls = 0;
      final client = _client((_) async {
        calls++;
        return http.Response('', 429, headers: {'retry-after': '120'});
      });
      await expectLater(client.search('A'), _fails(MangaDexIssue.limited));
      await expectLater(client.search('B'), _fails(MangaDexIssue.limited));
      expect(calls, 1);
    },
  );

  test('the latest valid deadline controls the next manual request', () async {
    final start = DateTime.utc(2026, 12, 31, 23, 59, 30);
    final reset = start.add(const Duration(seconds: 42));
    final epoch = (reset.millisecondsSinceEpoch ~/ 1000).toString();
    final later = HttpDate.format(start.add(const Duration(seconds: 90)));
    for (final (server, retry, delay) in [
      (epoch, '15', 42),
      (epoch, later, 90),
      ('9223372036854775807', '180', 180),
      (epoch, 'invalid', 42),
      ('0', '86401', 60),
      ('0', 'Thu, 01 Jan 1970 00:00:00 GMT', 60),
    ]) {
      var now = start;
      var calls = 0;
      final client = MangaDexClient(
        now: () => now,
        client: MockClient((request) async {
          if (++calls > 1) return _page([]);
          return http.Response(
            '',
            429,
            headers: {'x-ratelimit-retry-after': server, 'retry-after': retry},
          );
        }),
      );
      addTearDown(client.close);
      await expectLater(client.search('A'), _fails(MangaDexIssue.limited));
      final expected = start.add(Duration(seconds: delay));
      expect(client.retryWindow?.until.toUtc(), expected);
      now = expected.subtract(const Duration(milliseconds: 10));
      expect(client.retryWindow?.delay, const Duration(milliseconds: 10));
      await expectLater(client.search('A'), _fails(MangaDexIssue.limited));
      expect(calls, 1);
      now = expected;
      expect(client.retryWindow, isNull);
      expect((await client.search('B')).items, isEmpty);
      expect(calls, 2);
    }
  });

  test('replacement and closing cancel even if the transport stalls', () async {
    final first = Completer<http.AbortableRequest>();
    final second = Completer<http.AbortableRequest>();
    final client = MangaDexClient(
      client: MockClient.streaming((request, _) async {
        (first.isCompleted ? second : first).complete(
          request as http.AbortableRequest,
        );
        await request.abortTrigger;
        return http.StreamedResponse(const Stream.empty(), 200);
      }),
    );
    final a = expectLater(client.search('A'), _fails(MangaDexIssue.cancelled));
    final request = await first.future;
    final b = expectLater(client.search('B'), _fails(MangaDexIssue.cancelled));
    await request.abortTrigger;
    await a;
    await second.future;
    client.close();
    await b;
    await expectLater(client.search('C'), _fails(MangaDexIssue.cancelled));
  });
}
