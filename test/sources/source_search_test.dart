import 'dart:async';
import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shiori/core/xpath/tiny_xpath.dart';
import 'package:shiori/data/sources/source_library.dart';
import 'package:shiori/data/sources/source_matching.dart';
import 'package:shiori/data/sources/source_spec.dart'
    show valuesAt, validatePath;

import 'fixtures.dart';

Matcher issue(SourceIssue issue) =>
    isA<SourceFailure>().having((e) => e.issue, 'issue', issue);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('unambiguous numbers only, with full-width and Chinese labels', () {
    const good = {
      '01': 1,
      '第 １２ 話': 12,
      '第九十九集': 99,
      '第一百零二回': 102,
      'Episode 1': 1,
      'EP.02': 2,
      '1.0': 1,
      '第十三话[1080P]': 13,
      '#300': 300,
      '〇七': 7,
    };
    for (final e in good.entries) {
      expect(sourceEpisodeNumber(e.key), e.value, reason: e.key);
    }
    for (final s in [
      '',
      '0',
      '先行版',
      '预告1',
      '01-20',
      '第 3.5 集',
      'SP 1',
      '1.2',
      'OVA',
      'Season 1 Episode 2',
      '第十十话',
      '第四集 预告',
    ]) {
      expect(sourceEpisodeNumber(s), isNull, reason: s);
    }
  });

  test(
    'exact title and season aliases never choose a film or different season',
    () {
      final hits = [
        for (final t in ['星路', '星路 剧场版', '星路 第2期', '星路第3季', '星路 第二季 OVA'])
          SourceHit(sourceId: 'a', title: t, reference: t),
      ];
      expect(matchSourceTitle([testName, '星路'], hits).single.title, '星路 第2期');
      expect(matchSourceTitle(['星路 S2'], hits).single.title, '星路 第2期');
      expect(matchSourceTitle(['星路'], hits).single.title, '星路');
      expect(matchSourceTitle(['星'], hits), isEmpty);
      expect(matchSourceTitle(['星路', 'Star Road Season 2'], hits), isEmpty);
      const sequel = SourceHit(
        sourceId: 'a',
        title: 'Encore!!',
        reference: '2',
      );
      expect(matchSourceTitle(['Encore!'], [sequel]), isEmpty);
      expect(matchSourceTitle(['Encore！！'], [sequel]), [sequel]);
      expect(
        matchSourceTitle(
          ['Show! Season 2'],
          const [
            SourceHit(sourceId: 'a', title: 'SHOW 2nd season', reference: 'x'),
          ],
        ).single.reference,
        'x',
      );
      expect(
        matchSourceTitle(
          ['葬送的芙莉莲'],
          const [SourceHit(sourceId: 'a', title: '葬送的芙莉蓮', reference: 'f')],
        ).single.reference,
        'f',
      );
      expect(
        matchSourceTitle(
          ['进击的巨人'],
          const [SourceHit(sourceId: 'a', title: '進擊的巨人', reference: 't')],
        ).single.reference,
        't',
      );
      expect(sourceEpisodeNumber('第01话 冒险的结束'), 1);
      expect(sourceEpisodeNumber('第12集[简中][1080p]'), 12);
      expect(sourceEpisodeNumber('EP03[BD]'), 3);
      expect(sourceEpisodeNumber('第04话 特别篇 SP'), isNull);
      expect(sourceEpisodeNumber('第05话 05-06'), isNull);
    },
  );

  // Bangumi #55770 has a Chinese title, a Japanese title and an English alias.
  const aliases = ['进击的巨人', '進撃の巨人', 'attack on titan'];

  test('a third exact alias can fill a spare query without guessing', () async {
    var duplicate = false;
    final reader = SourceFixture((request, _) {
      if (request.uri.path != '/search') return roadHtml();
      if (request.uri.queryParameters['q'] != aliases.last) return '<html/>';
      return searchHtml(title: 'Attack on Titan') +
          (duplicate ? searchHtml(title: 'Attack on Titan', id: '20') : '');
    });
    final library = await installed(reader, xpathRule());
    addTearDown(library.dispose);
    final match = await library.search(aliases).single;
    expect(match.roads.single.title, 'Attack on Titan');
    expect(
      reader.requests.take(3).map((r) => r.uri.queryParameters['q']),
      aliases,
    );
    duplicate = true;
    reader.requests.clear();
    final ambiguous = await library.search(aliases).single;
    expect(ambiguous.failure?.issue, SourceIssue.missing);
    expect(reader.requests, hasLength(3));
  });

  test('a third alias respects season, query order and the existing cap', () {
    const sequel = ['星路第二季', '星道第2期'];
    expect(buildSourceQueries([...sequel, 'Star Road']), sequel);
    expect(buildSourceQueries([...sequel, 'Star Road S1']), sequel);
    expect(buildSourceQueries([...sequel, 'Star Road S2']), [
      ...sequel,
      'Star Road S2',
    ]);
    expect(buildSourceQueries(['星路！', '星道', 'Star Road']), ['星路！', '星道', '星路']);
  });

  test('aliases never retry a denied or rate-limited request', () async {
    final reader = SourceFixture();
    final library = await installed(reader, xpathRule());
    addTearDown(library.dispose);
    for (final reason in [
      SourceIssue.verification,
      SourceIssue.limited,
      SourceIssue.blocked,
    ]) {
      reader.requests.clear();
      reader.reply = (_, _) => throw SourceFailure(reason);
      final result = await library.search(aliases).single;
      expect(result.failure?.issue, reason);
      expect(reader.requests, hasLength(1));
    }
  });

  test('XPath selectors are validated; branch fallback is explicit', () async {
    for (final s in [
      "//a[starts-with(@href,'/ep/')]",
      '.',
      './@title',
      './text()',
      '//html/body//li[1]/a/@title',
    ]) {
      expect(TinyXPath.supports(s), isTrue, reason: s);
    }
    for (final s in [
      '//a[',
      '//',
      '//a[text()="x"]',
      '//a/ancestor::li',
      '//*[matches(@name, ".*")]',
    ]) {
      expect(TinyXPath.supports(s), isFalse, reason: s);
    }
    final reader = SourceFixture();
    final library = await installed(
      reader,
      xpathRule()..['chapterResult'] = '//a/ancestor::li | //a',
    );
    addTearDown(library.dispose);
    final row = (await library.search([testName]).single).roads.single;
    expect(row.episodes.keys, orderedEquals([1, 3]));
    expect(reader.requests.first.uri.queryParameters['q'], testName);
    expect(library.pageFor(row, 1)?.toString(), 'https://a.example/ep/1');
    expect(library.pageFor(row, 2), isNull);
    final stream = await library.resolve(row, 3, hlsOnly: true);
    expect(stream.m3u8Url, 'https://cdn.example/show.m3u8');
    expect(stream.headers['Referer'], 'https://a.example/');
    expect(stream.headers['User-Agent'], isNotEmpty);
    expect(reader.played, hasLength(1));
    await expectLater(
      library.resolve(row, 2),
      throwsA(issue(SourceIssue.missing)),
    );
    await library.setEnabled(row.sourceId, false);
    expect(library.pageFor(row, 1), isNull);
    await expectLater(
      library.resolve(row, 1),
      throwsA(issue(SourceIssue.cancelled)),
    );
  });

  test(
    'XPath POST sends form body, strict matching ignores foreign detail links',
    () async {
      final reader = SourceFixture((request, _) {
        if (request.uri.path == '/search') {
          return searchHtml().replaceAll(
                '/detail',
                'https://foreign.example/detail',
              ) +
              searchHtml(title: '星路') +
              searchHtml(id: 'selected');
        }
        return roadHtml(
          contents: '''
          <a href="https://a.example/watch">第03集</a>
          <a href="/different">第03集</a>
          <a href="/sp">SP 04</a>
          <a href="/one" title="1"></a>
          <a href="/half">1.5</a>
          <a href="javascript:bad">2</a>
          <a href="file:///sdcard/stale">6</a>
          <a href="https://attacker.example/watch">7</a>
          <a href="/next">11</a>
        ''',
        );
      });
      final library = await installed(reader, xpathRule()..['usePost'] = true);
      addTearDown(library.dispose);
      final road = (await library.search([testName]).single).roads.single;
      expect(road.episodes.keys, orderedEquals([1, 11]));
      expect(road.detailUrl, 'https://a.example/detail/selected');
      expect(reader.requests.first.uri.hasQuery, isFalse);
      expect(
        Uri.splitQueryString(reader.requests.first.postData!)['q'],
        testName,
      );
      expect(
        reader.requests.first.headers['content-type'],
        contains('form-urlencoded'),
      );
    },
  );

  test(
    'only same-host HTML navigation is upgraded, without an HTTP request or media fallback',
    () async {
      const unsafe = [
        'http://else.example/detail/1',
        'http://static.example/detail/1',
        'http://sub.a.example/detail/1',
        'http://a.example.evil.example/detail/1',
        'http://user@a.example/detail/1',
        'http://a.example@other.example/detail/1',
        'http://@a.example/detail/1',
        'http://a.example:80/detail/1',
        'http://a.example:443/detail/1',
        'http://a.example:8080/detail/1',
        'http://a%2eexample/detail/1',
        'http://a.example./detail/1',
        'http://a.example%2f.evil.example/detail/1',
        r'http://a.example\@evil.example/detail/1',
        'http://a.example//evil.example/detail/1',
        'http://a.example/path%0d%0aInjected',
        'http://a.example/root/../detail/1',
        'http://a.example/root/%2e%2e/detail/1',
        'http://a.example/root/%252F%252Fevil.example',
        'http://a.example/root?url=http://else.example',
        'http://a.example/stream.flv',
        'http://a.example/segment.m4s',
        'http://a.example/subtitle.vtt',
        'http://a.example/stream.m3u8',
        'http://a.example/file.mp4?token=bad',
      ];
      final reader = SourceFixture(
        (request, _) => switch (request.uri.path) {
          '/search' => [
            for (final url in ['HTTP://A.EXAMPLE/detail/10', ...unsafe])
              '<article class="show"><a href="$url">$testName</a></article>',
          ].join(),
          '/detail/10' => roadHtml(
            contents: [
              '<a href="http://a.example/watch/1">1</a>',
              '<a href="http://a.example/watch/3?lang=zh">3</a>',
              for (final (i, url) in unsafe.indexed)
                '<a href="$url">${i + 10}</a>',
            ].join(),
          ),
          _ => '<video src="http://a.example/master.m3u8"></video>',
        },
      );
      final library = await installed(
        reader,
        xpathRule()..['referer'] = 'https://static.example/',
      );
      addTearDown(library.dispose);
      final row = (await library.search([testName]).single).roads.single;
      expect(row.detailUrl, 'https://a.example/detail/10');
      expect(row.episodes, {
        1: 'https://a.example/watch/1',
        3: 'https://a.example/watch/3?lang=zh',
      });
      await expectLater(
        library.resolve(row, 1),
        throwsA(issue(SourceIssue.unsupported)),
      );
      expect(reader.played, isEmpty);
      expect(reader.requests.map((r) => r.uri.path), [
        '/search',
        '/detail/10',
        '/watch/1',
      ]);
      expect(
        reader.requests.every((r) => r.uri.origin == 'https://a.example'),
        isTrue,
      );
    },
  );

  test('a second approved host may not upgrade links to the base site', () async {
    final reader = SourceFixture(
      (request, _) => request.uri.path == '/search'
          ? '<article class="show"><a href="http://a.example/detail/10">$testName</a></article>'
                '<article class="show"><a href="https://aux.example/detail/20">$testName</a></article>'
          : roadHtml(
              contents:
                  '<a href="http://a.example/watch/1">1</a>'
                  '<a href="https://a.example/watch/2">2</a>',
            ),
    );
    final library = await installed(
      reader,
      xpathRule()..['searchURL'] = 'https://aux.example/search?q=@keyword',
    );
    addTearDown(library.dispose);
    final result = await library.search([testName]).single;
    expect(result.roads.single.detailUrl, 'https://aux.example/detail/20');
    expect(result.roads.single.episodes, {2: 'https://a.example/watch/2'});
    expect(reader.requests.map((r) => r.uri.origin), [
      'https://aux.example',
      'https://aux.example',
    ]);
  });

  test('a configured selector template cannot opt into HTTPS upgrades', () async {
    final rule = animekoRule();
    rule['arguments']['searchConfig']['selectorSubjectFormatIndexed']['linkTemplate'] =
        'http://shows.example/detail/{value}';
    final reader = SourceFixture(
      (_, _) => '<article><h2>$testName</h2><a href="10">More</a></article>',
    );
    final library = await installed(reader, {
      'mediaSources': [rule],
    });
    addTearDown(library.dispose);
    expect(await library.lookup(library.entries.single.id, testName), isEmpty);
    expect(reader.requests, hasLength(1));
  });

  test(
    'do not upgrade non-HTTPS static configuration or API responses',
    () async {
      final rule = xpathRule()
        ..['searchMode'] = 'api'
        ..['searchApiConfig'] = {
          'request': {'url': 'https://a.example/search?q=@keyword'},
        };
      final reader = SourceFixture(
        (_, _) => {
          'data': [
            {'name': testName, 'url': 'http://a.example/detail/10'},
          ],
        },
      );
      final library = await installed(reader, rule);
      addTearDown(library.dispose);
      expect(
        await library.lookup(library.entries.single.id, testName),
        isEmpty,
      );
      final insecure = xpathRule()
        ..['searchURL'] = 'http://a.example/search?q=@keyword';
      await expectLater(
        library.preview(jsonEncode(insecure)),
        throwsA(issue(SourceIssue.blocked)),
      );
      expect(reader.requests, hasLength(1));
    },
  );

  test(
    'chapter links stay attached to explicit channel identities, not order',
    () async {
      final first = roadHtml(
        id: 'a',
        name: 'Line',
        contents: '<a href="/a/1">01</a>',
      );
      final second = roadHtml(
        id: 'b',
        name: 'Line',
        contents: '<a href="/b/1">01</a>',
      );
      var order = first + second;
      final reader = SourceFixture(
        (request, _) => request.uri.path == '/search' ? searchHtml() : order,
      );
      final library = await installed(reader, xpathRule());
      addTearDown(library.dispose);
      final hit = (await library.lookup(
        library.entries.first.id,
        testName,
      )).single;
      final a = await library.inspect(hit);
      order = second + first;
      final b = await library.inspect(hit);
      expect(a.first.id, b.last.id);
      expect(a.first.id, isNot(a.last.id));
      expect(a.first.id, matches(RegExp(r'^[0-9a-f]{64}$')));
      expect(a.first.rememberable, isTrue);
      order = first + second.replaceFirst('line-b', 'line-a');
      final twins = await library.inspect(hit);
      expect(twins.every((line) => !line.rememberable), isTrue);
      expect(twins.first.id, isNot(twins.last.id));
      order = first + first;
      expect(await library.inspect(hit), hasLength(1));
    },
  );

  test(
    'API nested POST templates preserve Unicode, escaped text and sort numbers',
    () async {
      const query = '星路 & "新"';
      final reader = SourceFixture((request, _) {
        if (request.uri.path == '/titles') {
          return {
            'items': [
              {'id': 19, 'title': query},
            ],
          };
        }
        if (request.uri.path == '/episodes') {
          return {
            'seasons': [
              {'name': 'S2 & 完结'},
            ],
            'episodes': [
              {'number': 3, 'url': 'third part#&'},
              {'number': 1, 'url': 'first'},
              {'number': 1.5, 'url': 'special'},
            ],
          };
        }
        return '<video><source src="/media.mp4"><source src="https://cdn.example/live.m3u8"></video>';
      });
      final library = await installed(reader, apiRule());
      addTearDown(library.dispose);
      final road = (await library.search([query]).single).roads.single;
      final post = reader.requests.first;
      expect(jsonDecode(post.postData!), {
        'title': query,
        'filter': {
          'type': [2],
        },
      });
      expect(post.uri.queryParameters['limit'], '30');
      expect(reader.requests.last.uri.queryParameters['show'], '19');
      expect(road.episodes.keys, orderedEquals([3, 1]));
      final url = library.pageFor(road, 3)!;
      expect(url.path, '/watch/19');
      expect(url.queryParameters, {
        'episode': 'third part#&',
        'order': '1',
        'season': 'S2 & 完结',
      });
      expect(
        (await library.resolve(road, 1, hlsOnly: true)).m3u8Url,
        'https://cdn.example/live.m3u8',
      );
    },
  );

  test(
    'delimited API media links are refreshed, never persisted or reused on next episode',
    () async {
      int issued = 0;
      final rule = apiRule(direct: true)
        ..['chapterApiConfig'] = {
          'request': {'url': 'https://api.shows.example/episodes?ref=@source'},
          'format': 'delimited',
          'roadNamesPath': r'$.list[0].names',
          'roadEpisodesPath': r"$.list[0]['media']",
        };
      final reader = SourceFixture((request, _) {
        if (request.uri.path == '/titles') {
          return {
            'items': [
              {'id': 10, 'title': testName},
            ],
          };
        }
        issued++;
        return {
          'list': [
            {
              'names': r'East$$$West',
              'media':
                  r'1$https://cdn.example/first.m3u8?token='
                  '$issued'
                  r'#第2集$https://cdn.example/second.m3u8?token='
                  '$issued'
                  r'$$$EP01$https://other.example/show.mp4',
            },
          ],
        };
      });
      final library = await installed(reader, rule);
      addTearDown(library.dispose);
      final roads = (await library.search([testName]).single).roads;
      expect(roads.map((e) => e.name), orderedEquals(['East', 'West']));
      expect(issued, 1);
      expect(roads.first.episodes.values.join(), isNot(contains('token')));
      expect(library.pageFor(roads.first, 1), isNull);
      expect(
        (await library.resolve(roads.first, 1)).m3u8Url,
        'https://cdn.example/first.m3u8?token=2',
      );
      expect(
        (await library.resolve(roads.first, 2)).m3u8Url,
        'https://cdn.example/second.m3u8?token=3',
      );
      await expectLater(
        library.resolve(roads.last, 1, hlsOnly: true),
        throwsA(issue(SourceIssue.unsupported)),
      );
      final storage = (await SharedPreferences.getInstance()).getString(
        'shiori_subscriptions_v1',
      )!;
      expect(storage, isNot(contains('token')));
    },
  );

  test(
    'API search may lead to XPath episodes; generated details use escaped IDs',
    () async {
      final rule = xpathRule();
      rule['searchMode'] = 'api';
      rule['searchApiConfig'] = {
        'request': {'url': 'https://a.example/list?word=@keyword'},
        'listPath': r'$.result[*]',
        'namePath': r'$.name',
        'sourcePath': r'$.code',
        'sourceTemplate': 'https://a.example/detail/@source',
      };
      final reader = SourceFixture(
        (request, _) => request.uri.path == '/list'
            ? {
                'result': [
                  {'name': testName, 'code': 'story?key=hello'},
                ],
              }
            : roadHtml(),
      );
      final library = await installed(reader, rule);
      addTearDown(library.dispose);
      final batch = await library.search([testName]).single;
      expect(batch.roads.single.episodes.length, 2);
      expect(reader.requests.last.uri.hasQuery, isFalse);
      expect(reader.requests.last.uri.pathSegments.last, 'story?key=hello');
    },
  );

  test('restricted JSON paths reject wild expressions', () {
    for (final s in [r'$.items[*]', r'$.list[0].name', r"$['grid'][0]['ep']"]) {
      validatePath(s);
    }
    for (final s in [
      r'$..secret',
      r'$.a[?(@.id>0)]',
      r'$[1:3]',
      r'$[-1]',
      r'$[foo]',
    ]) {
      expect(() => validatePath(s), throwsA(issue(SourceIssue.unsupported)));
    }
    expect(
      valuesAt({
        'q': [
          {'p': 1},
          {'p': 2},
        ],
      }, r'$.q[*].p'),
      [1, 2],
    );
  });

  test(
    'Animeko web-selector indexed CSS titles and grouped lines restore safely',
    () async {
      final reader = SourceFixture(
        (request, _) => request.uri.path.startsWith('/find')
            ? '<article><h2>$testName</h2><a href="10">open</a></article>'
            : '''
       <div id="tabs"><span>Pink</span><span>Green</span></div>
       <ul class="episodes"><li><a href="/a/1">1</a></li></ul>
       <ul class="episodes"><li><a href="/b/2">2</a></li></ul>''',
      );
      final library = await installed(reader, {
        'schemaVersion': 2,
        'mediaSources': [animekoRule()],
      });
      addTearDown(library.dispose);
      final row = library.entries.single;
      expect(row.format, SourceFormat.animeko);
      expect(SourceEntry.restore(row.toStorage()).id, row.id);
      final roads = (await library.search([testName]).single).roads;
      expect(roads.map((r) => r.name), orderedEquals(['Pink', 'Green']));
      expect(roads.last.episodes.keys, [2]);
      expect(reader.requests.last.uri.path, '/detail/10');
      final second = SourceLibrary(reader: reader);
      addTearDown(second.dispose);
      await second.restore();
      expect(second.entries.single.id, row.id);
      expect(
        (await second.search([testName]).single).roads.last.id,
        roads.last.id,
      );
    },
  );

  for (final explicit in [false, true]) {
    test(
      'Animeko JSON search accepts ${explicit ? 'explicit' : 'omitted'} fallback columns',
      () async {
        final rule = animekoRule();
        final config =
            rule['arguments']['searchConfig'] as Map<String, dynamic>;
        config['subjectFormatId'] = 'json-path-indexed';
        if (explicit) {
          config['selectorSubjectFormatJsonPathIndexed'] = {
            'selectNames': r"$.list[*]['title','name']",
            'selectLinks': r"$.list[*]['url', 'link']",
          };
        }
        final rows = [
          {'title': 'No link'},
          {'link': '/detail/1'},
          {'name': testName, 'link': '/detail/2'},
          {
            'title': 'Other season',
            'name': testName,
            'url': '/detail/3',
            'link': '/detail/4',
          },
        ];
        final reader = SourceFixture((request, _) {
          if (request.uri.path.startsWith('/find')) {
            expect(request.headers['accept'], startsWith('application/json'));
            return explicit ? {'list': rows} : rows;
          }
          return '<ul class="episodes"><li><a href="/play/1">1</a></li></ul>';
        });
        final library = await installed(reader, {
          'schemaVersion': 2,
          'mediaSources': [rule],
        });
        addTearDown(library.dispose);
        final restored = SourceEntry.restore(
          library.entries.single.toStorage(),
        );
        expect(restored.id, library.entries.single.id);
        final hits = await library.lookup(restored.id, testName);
        expect(hits.map((hit) => hit.title), [testName, 'Other season']);
        expect(hits.map((hit) => Uri.parse(hit.reference).path), [
          '/detail/2',
          '/detail/3',
        ]);
        final road = (await library.search([testName]).single).roads.single;
        expect(road.episodes[1], 'https://shows.example/play/1');
        expect(reader.requests.last.uri.path, '/detail/2');
        expect(reader.requests.last.headers['accept'], isNull);
      },
    );
  }

  test(
    'Animeko fallback keys cannot evaluate expressions or join result lists',
    () async {
      final library = SourceLibrary(reader: SourceFixture());
      addTearDown(library.dispose);
      for (final names in [
        r"$[*]['name',@.call()]",
        r"$[*]['title','name'].title",
        r"$.other[*]['title','name']",
        r"$[*]['title','name','label']",
      ]) {
        final rule = animekoRule();
        final config =
            rule['arguments']['searchConfig'] as Map<String, dynamic>;
        config['subjectFormatId'] = 'json-path-indexed';
        config['selectorSubjectFormatJsonPathIndexed'] = {
          'selectNames': names,
          'selectLinks': r"$[*].url",
        };
        await expectLater(
          library.preview(jsonEncode(rule)),
          throwsA(issue(SourceIssue.unsupported)),
          reason: names,
        );
      }
    },
  );

  test(
    'Animeko JSONPath selectors pair within a row, with CSS numeric nth-child',
    () async {
      final rule = animekoRule();
      final config = rule['arguments']['searchConfig'] as Map<String, dynamic>;
      config['subjectFormatId'] = 'json-path-indexed';
      config['selectorSubjectFormatJsonPathIndexed'] = {
        'selectNames': r"$.list[*]['title']",
        'selectLinks': r'$.list[*].id',
        'linkTemplate': '/series/{value}.html',
      };
      config['channelFormatId'] = 'no-channel';
      config['selectorChannelFormatNoChannel'] = {
        'selectEpisodes': 'main > div:nth-child(2) > a',
      };
      final reader = SourceFixture(
        (request, _) => request.uri.path.startsWith('/find')
            ? {
                'list': [
                  {'title': 'Missing ID'},
                  {'title': testName, 'id': '12?token=abc'},
                  {'id': 13},
                ],
              }
            : '<main><div><a href="/advert">1</a></div><div><a href="/show">1</a></div></main>',
      );
      final library = await installed(reader, {
        'exportedMediaSourceDataList': {
          'mediaSources': [rule],
        },
      });
      addTearDown(library.dispose);
      final road = (await library.search([testName]).single).roads.single;
      expect(road.episodes[1], 'https://shows.example/show');
      expect(reader.requests.last.uri.query, isEmpty);
      expect(reader.requests.last.uri.pathSegments.last, '12?token=abc.html');
      config['selectorSubjectFormatJsonPathIndexed']['selectLinks'] =
          r'$.items[*].id';
      await expectLater(
        library.preview(jsonEncode(rule)),
        throwsA(issue(SourceIssue.unsupported)),
      );
    },
  );

  test(
    'one slow site does not delay other batches; concurrency is bounded and cancelable',
    () async {
      final gates = <Completer<void>>[];
      final reader = SourceFixture((request, token) async {
        if (request.uri.path == '/search') {
          if (request.uri.host == 'e.example') return searchHtml();
          final hold = Completer<void>();
          gates.add(hold);
          await Future.any([token.whenCancel, hold.future]);
          if (token.isCancelled) {
            throw const SourceFailure(SourceIssue.cancelled);
          }
          return searchHtml();
        }
        return roadHtml();
      });
      final library = await installed(reader, [
        for (final id in ['a', 'b', 'c', 'd', 'e', 'f', 'g'])
          xpathRule(name: id),
      ]);
      addTearDown(library.dispose);
      final token = CancelToken();
      final first = await library
          .search(
            [testName],
            preferredSourceId: library.entries[4].id,
            cancelToken: token,
          )
          .first;
      expect(reader.requests.first.uri.host, 'e.example');
      expect(first.sourceName, 'e');
      expect(reader.peak, lessThanOrEqualTo(4));
      expect(first.priority, 4);
      await Future<void>.delayed(Duration.zero);
      expect(reader.tokens.every((t) => t.isCancelled), isTrue);
      for (final g in gates) {
        g.complete();
      }
    },
  );

  test(
    'timeouts, challenges and scope changes are never interpreted as an empty season',
    () async {
      final reader = SourceFixture((request, cancel) async {
        if (request.uri.host == 'slow.example') {
          await cancel.whenCancel;
          throw const SourceFailure(SourceIssue.cancelled);
        }
        return '<form action="/verify">required</form>';
      });
      final library = await installed(reader, [
        xpathRule(name: 'slow'),
        xpathRule(name: 'gate')
          ..['antiCrawlerConfig'] = {
            'enabled': true,
            'captchaDetectType': 1,
            'captchaDetectValue': "//form[contains(@action,'/verify')]",
            'captchaScript': 'ignored',
          },
      ], budget: const Duration(milliseconds: 100));
      addTearDown(library.dispose);
      final rows = await library.search([testName]).toList();
      expect(
        rows.map((e) => e.failure?.issue),
        unorderedEquals([SourceIssue.timeout, SourceIssue.verification]),
      );
      expect(
        jsonEncode(library.entries.last.toStorage()),
        isNot(contains('captchaScript')),
      );
      expect(reader.tokens.every((t) => t.isCancelled), isTrue);
      final token = CancelToken()..cancel();
      expect(
        await library.search([testName], cancelToken: token).toList(),
        isEmpty,
      );
    },
  );

  test(
    'ambiguous or missing title can be pinned explicitly to one subject and site',
    () async {
      final reader = SourceFixture(
        (request, _) => request.uri.path == '/search'
            ? searchHtml() + searchHtml(id: '20')
            : roadHtml(),
      );
      final rule = animekoRule();
      final library = await installed(reader, [xpathRule(), rule]);
      addTearDown(library.dispose);
      final entry = library.entries.first;
      await library.setEnabled(library.entries.last.id, false);
      expect(
        (await library.search([testName]).single).failure?.issue,
        SourceIssue.missing,
      );
      final hits = await library.lookup(entry.id, testName);
      await library.match('bgm:12', testName, hits.last);
      expect(library.matchFor(entry.id, 'bgm:12'), testName);
      final row = (await library.search([
        'Other',
      ], subjectKey: 'bgm:12').single).roads.single;
      expect(row.detailUrl, 'https://a.example/detail/20');
      expect(
        (await library.search(['Other'], subjectKey: 'bgm:13').single).roads,
        isEmpty,
      );
      final restored = SourceLibrary(reader: reader);
      addTearDown(restored.dispose);
      await restored.restore();
      expect(restored.matchFor(entry.id, 'bgm:12'), testName);
      await restored.clearMatch(entry.id, 'bgm:12');
      expect(restored.matchFor(entry.id, 'bgm:12'), isNull);
    },
  );

  test(
    'larger HTML pages parse outside the UI isolate without changing results',
    () async {
      final pad = '<!--${'x' * 10000}-->';
      final reader = SourceFixture(
        (request, _) =>
            pad +
            (request.uri.path == '/search'
                ? searchHtml()
                : request.uri.path.startsWith('/detail')
                ? roadHtml()
                : '<video src="/media.mov"></video>'),
      );
      final library = await installed(reader, xpathRule());
      addTearDown(library.dispose);
      final batch = await library.search([testName]).single;
      expect(batch.failure, isNull);
      final stream = await library.resolve(batch.roads.first, 1);
      expect(stream.m3u8Url, 'https://a.example/media.mov');
    },
  );
}
