import 'dart:convert';

import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shiori/data/bangumi_bridge.dart' show bangumiWatchUrl;
import 'package:shiori/data/downloads/download_models.dart';
import 'package:shiori/data/downloads/subscription_download.dart';
import 'package:shiori/data/sources/source_library.dart';
import 'package:shiori/services/watch_network.dart';

import 'fixtures.dart';

Map<String, dynamic> _rule({
  bool fallback = false,
  String episodePage = 'https://shows.example/episodes/{subjectId}/{id}',
  int interval = 0,
  String searchHeaders = '',
  String searchBody = '{"q":"{keyword}","page":{page}}',
}) => {
  'id': 'example',
  'factoryId': 'json-api',
  'arguments': {
    'name': 'API',
    'searchConfig': {
      'baseUrl': 'https://shows.example',
      'requestInterval': interval,
      'search': {
        'request': {
          'url': 'https://api.shows.example/find',
          'method': 'POST',
          'headers': searchHeaders,
          'body': searchBody,
        },
      },
      'subject': {
        'request': {'url': 'https://api.shows.example/show/{id}'},
        'channelFormatId': 'grouped',
        'episodes': {
          'selectSort': r'$.number',
          'selectType': r'$.kind',
          'typeMapping': 'main=MainStory\nsp=SP',
          'episodeUrlTemplate': episodePage,
        },
      },
      'play': {
        'request': {
          'url': 'https://api.shows.example/play',
          'method': 'POST',
          'body': '{"episode_id":{id}}',
        },
        'selectCandidates': r'$.candidates[*]',
        'selectCandidateChannel': r'$.channel',
        'fallbackToFirstCandidate': fallback,
      },
    },
  },
};

SourceFixture _site(Object response) => SourceFixture(
  (request, _) => switch (request.uri.path) {
    '/find' => [
      {'id': 13, 'title': testName},
    ],
    '/show/13' => {
      'sources': [
        {
          'name': 'North',
          'episodes': [
            {'id': 328, 'number': 1, 'kind': 'sp'},
            {'id': 329, 'number': 1, 'kind': 'main'},
          ],
        },
      ],
    },
    '/play' => response,
    _ => throw StateError('Unexpected metadata endpoint'),
  },
);

Matcher _rejects(SourceIssue issue) =>
    throwsA(isA<SourceFailure>().having((e) => e.issue, 'issue', issue));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  const wrong = {'channel': 'West', 'url': 'https://cdn.example/west.m3u8'};
  const right = {'channel': 'north', 'url': 'https://cdn.example/north.m3u8'};

  test('a missing channel does not silently play a different line', () async {
    final reader = _site({
      'candidates': [wrong],
      'url': 'https://cdn.example/default.m3u8',
    });
    final library = await installed(reader, _rule());
    addTearDown(library.dispose);
    final row = (await library.search([testName]).single).roads.single;
    await expectLater(library.resolve(row, 1), _rejects(SourceIssue.missing));
    expect(reader.played, isEmpty);
    reader.reply = (_, _) => {
      'candidates': [wrong, right],
    };
    final media = await library.resolve(row, 1);
    expect(media.m3u8Url, right['url']);
  });

  test('an exact channel beats an earlier case-insensitive match', () async {
    const exact = {
      'channel': 'North',
      'url': 'https://cdn.example/exact.m3u8',
      'intro': {'start': 15, 'end': 104},
    };
    final reader = _site({
      'outro': {'start': 1380, 'end': 1470},
      'candidates': [
        {
          ...right,
          'intro': {'start': 0, 'end': 89},
        },
        exact,
      ],
    });
    final library = await installed(reader, _rule());
    addTearDown(library.dispose);
    final road = (await library.search([testName]).single).roads.single;
    final result = await library.resolve(road, 1);
    expect(result.m3u8Url, exact['url']);
    expect(result.sections.single.start, const Duration(seconds: 15));
    expect(result.sections.single.end, const Duration(seconds: 104));
    expect(reader.played.single.toString(), exact['url']);
  });

  for (final issue in [SourceIssue.limited, SourceIssue.verification]) {
    test(
      'a download skips only the rejected episode ID for this round ($issue)',
      () async {
        const west = {
          'channel': 'West',
          'url': 'https://cdn.example/west.m3u8',
        };
        const east = {
          'channel': 'East',
          'url': 'https://cdn.example/east.m3u8',
        };
        final requested = <int>[];
        var rejected = true;
        final reader = SourceFixture((request, _) {
          switch (request.uri.path) {
            case '/find':
              return [
                {'id': 13, 'title': testName},
              ];
            case '/show/13':
              return {
                'sources': [
                  for (final (name, id) in [
                    ('North', 329),
                    ('West', 329),
                    ('East', 330),
                  ])
                    {
                      'name': name,
                      'episodes': [
                        {'id': id, 'number': 1, 'kind': 'main'},
                      ],
                    },
                ],
              };
            case '/play':
              final id = jsonDecode(request.postData!)['episode_id'] as int;
              requested.add(id);
              if (id == 329 && rejected) throw SourceFailure(issue);
              return {
                'candidates': [id == 329 ? west : east],
              };
            default:
              throw StateError('Unexpected metadata endpoint');
          }
        });
        final library = await installed(reader, _rule());
        addTearDown(library.dispose);
        final downloads = SubscriptionDownload(library, WatchNetwork());
        addTearDown(downloads.dispose);
        final task = DownloadTaskRecord.fromJson({
          'id': 'bgm:12|1|sub',
          'animeSlug': 'bgm:12',
          'watchUrl': bangumiWatchUrl(12, 100, 1),
          'episodeNumber': 1,
          'enTitle': testName,
          'audio': 'sub',
          'status': 'resolving',
        });
        Future<List<String>> candidates() => downloads
            .candidates(task, CancelToken())
            .map((candidate) => candidate.$1.m3u8Url)
            .toList();

        expect(await candidates(), [east['url']]);
        expect(requested, [329, 330]);

        // A new attempt may query 329 again. A valid response without North
        // must still allow West to use that same episode ID.
        requested.clear();
        rejected = false;
        expect(await candidates(), [west['url'], east['url']]);
        expect(requested.first, 329);
      },
    );
  }

  test(
    'explicit fallback skips unusable candidates and prefers matching lines',
    () async {
      final reader = _site({
        'candidates': [
          {'url': <String>[]},
          wrong,
          right,
        ],
      });
      final library = await installed(reader, _rule(fallback: true));
      addTearDown(library.dispose);
      final row = (await library.search([testName]).single).roads.single;
      expect((await library.resolve(row, 1)).m3u8Url, right['url']);
      reader.reply = (_, _) => {
        'candidates': [wrong],
      };
      expect((await library.resolve(row, 1)).m3u8Url, wrong['url']);
    },
  );

  test(
    'API lookup needs one detail read and a fresh media request on each play',
    () async {
      final reader = _site({
        'candidates': [right],
      });
      final library = await installed(
        reader,
        _rule(episodePage: '/播放/{subjectId}/{id}'),
      );
      addTearDown(library.dispose);
      final row = (await library.search([testName]).single).roads.single;
      expect(library.pageFor(row, 1), isNull);
      expect((await library.resolve(row, 1)).m3u8Url, right['url']);
      reader.reply = (_, _) => {
        'candidates': [
          {'channel': 'North', 'url': 'https://cdn.example/updated.m3u8'},
        ],
      };
      expect((await library.resolve(row, 1)).m3u8Url, endsWith('updated.m3u8'));
      expect(reader.requests.map((r) => r.uri.path), [
        '/find',
        '/show/13',
        '/play',
        '/play',
      ]);
      for (final play in reader.requests.skip(2)) {
        expect(jsonDecode(play.postData!), {'episode_id': 329});
        expect(
          play.episodePage,
          isTrue,
          reason: '404 or 410 concerns only this episode',
        );
      }
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getString('shiori_subscriptions_v1')!;
      expect(saved, isNot(contains('329')));
      expect(saved, isNot(contains('cdn.example')));
    },
  );

  test(
    'request interval also applies from lookup to automatic and manual details',
    () async {
      final reader = _site({});
      final library = await installed(reader, _rule(interval: 600000));
      addTearDown(library.dispose);
      final id = library.entries.single.id;
      final batch = await library.search([testName]).single;
      expect(batch.failure?.issue, SourceIssue.limited);
      final hit = SourceHit(sourceId: id, title: testName, reference: '13');
      await expectLater(library.inspect(hit), _rejects(SourceIssue.limited));
      expect(reader.requests, hasLength(1));
    },
  );

  test(
    'round-tripping ignored per-request headers preserves matching and playback IDs',
    () {
      final rule = _rule(
        searchHeaders:
            'Content-Type: application/json\nAuthorization: Bearer sb_publishable_abcdefghijklmnop',
      );
      final entry = SourceEntry.parse(rule);
      final encoded = jsonEncode(entry.toStorage());
      expect(encoded, isNot(contains('Authorization')));
      expect(encoded, isNot(contains('sb_publishable')));
      expect(
        SourceEntry.restore(jsonDecode(encoded) as Map<String, dynamic>).id,
        entry.id,
      );
    },
  );

  const catalog = 'https://shows.example/catalog/';
  Map<String, dynamic> catalogRule() {
    final rule = _rule();
    rule['arguments']['searchConfig']['headers'] = 'Referer: $catalog';
    return rule;
  }

  test('a catalog-only referer keeps manual matches across restarts', () async {
    final library = await installed(_site({}), catalogRule());
    addTearDown(library.dispose);
    final id = library.entries.single.id;
    final hit = (await library.lookup(id, testName)).single;
    await library.match('bgm:12', testName, hit);
    final reader = _site({
      'candidates': [right],
    });
    final restored = SourceLibrary(reader: reader);
    addTearDown(restored.dispose);
    await restored.restore();
    expect(restored.entries.single.id, id);
    expect(restored.matchFor(id, 'bgm:12'), testName);
    final result = await restored.search([
      'Other',
    ], subjectKey: 'bgm:12').single;
    final media = await restored.resolve(result.roads.single, 1);
    expect(
      reader.requests.every((r) => r.headers['referer'] == catalog),
      isTrue,
    );
    expect(media.headers['Referer'], 'https://shows.example/');
  });

  for (final original in [true, false]) {
    test(
      'retain a disabled source and its pre-fix match (first import: $original)',
      () async {
        final entry = SourceEntry.parse(catalogRule());
        // Earlier versions saved the same rule for both identities. A match
        // could have been made either at import time or after restarting.
        final id = sourceDigest([
          entry.slot,
          {...entry.data, 'referer': original ? catalog : ''},
        ]);
        final hit = SourceHit(sourceId: id, title: testName, reference: '13');
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(
          'shiori_subscriptions_v1',
          jsonEncode({
            'sources': [entry.toStorage()],
            'bindings': {
              sourceDigest([id, 'bgm:12']): {
                'id': id,
                'keyword': testName,
                'title': hit.title,
                'item': hit.identity,
              },
            },
          }),
        );
        final library = SourceLibrary(reader: _site({}));
        addTearDown(library.dispose);
        await library.restore();
        await library.install([entry]);
        expect(library.entries.single.id, id);
        expect(library.entries.single.enabled, isFalse);
        expect(library.matchFor(id, 'bgm:12'), testName);
        await library.setEnabled(id, true);
        final batch = await library.search([
          'Other',
        ], subjectKey: 'bgm:12').single;
        expect(batch.roads.single.sourceId, id);
        await library.clearMatch(id, 'bgm:12');
        final restored = SourceLibrary(reader: _site({}));
        addTearDown(restored.dispose);
        await restored.restore();
        expect(restored.entries.single.id, id);
        expect(restored.entries.single.enabled, isTrue);
        expect(restored.matchFor(id, 'bgm:12'), isNull);
      },
    );
  }

  test('a legacy match cannot follow a changed rule or directory', () {
    final original = SourceEntry.parse(catalogRule());
    final oldId = sourceDigest([
      original.slot,
      {...original.data, 'referer': catalog},
    ]);
    final changed = catalogRule();
    changed['arguments']['searchConfig']['headers'] =
        'Referer: https://shows.example/new/';
    for (final other in [
      SourceEntry.parse(changed),
      SourceEntry.parse(
        catalogRule(),
        directory: Uri.parse(animekoSubsDirectory),
      ),
    ]) {
      final saved = other.toStorage();
      expect(SourceEntry.restore(saved, boundIds: {oldId}).id, other.id);
      expect(SourceEntry.restore({...saved, 'legacyId': oldId}).id, other.id);
    }
  });

  test(
    'title text is escaped once, even inside a larger JSON string',
    () async {
      const title = '星 "路" {page} {id} \\';
      final reader = _site({});
      final library = await installed(
        reader,
        _rule(searchBody: '{"q":"%{keyword}%","p":{page},"k":"{keyword}"}'),
      );
      addTearDown(library.dispose);
      await library.lookup(library.entries.single.id, title);
      expect(jsonDecode(reader.requests.single.postData!), {
        'q': '%$title%',
        'p': 1,
        'k': title,
      });
    },
  );

  test('a search template cannot rely on a GET body or an ignored header', () {
    final rule = _rule();
    final request =
        rule['arguments']['searchConfig']['search']['request']
            as Map<String, dynamic>;
    request['method'] = 'GET';
    expect(() => SourceEntry.parse(rule), throwsA(isA<SourceFailure>()));
    request['body'] = '';
    request['headers'] = 'Accept: {keyword}';
    expect(() => SourceEntry.parse(rule), throwsA(isA<SourceFailure>()));
  });

  test('single-character titles still run an exact lookup', () async {
    const name = '蛍';
    final reader = SourceFixture(
      (request, _) =>
          request.uri.path == '/search' ? searchHtml(title: name) : roadHtml(),
    );
    final library = await installed(reader, xpathRule());
    addTearDown(library.dispose);
    final batch = await library.search([name]).single;
    expect(batch.roads.single.title, name);
    expect(reader.requests.first.uri.queryParameters['q'], name);
  });
  test('API-only headers and video referers remain isolated', () async {
    final reader = _site({
      'candidates': [right],
    });
    final rule = _rule();
    final config = rule['arguments']['searchConfig'] as Map<String, dynamic>;
    config['play']['referer'] = 'https://shows.example/player/';
    final library = await installed(reader, rule);
    addTearDown(library.dispose);
    final row = (await library.search([testName]).single).roads.single;
    final stream = await library.resolve(row, 1);
    expect(stream.headers['Referer'], 'https://shows.example/player/');
    expect(
      reader.requests.any((r) => r.headers.containsKey('referer')),
      isFalse,
    );
  });

  test(
    'a referer cannot persist private URL fragments or send them as headers',
    () {
      for (final play in [true, false]) {
        final rule = _rule();
        final config =
            rule['arguments']['searchConfig'] as Map<String, dynamic>;
        const address = 'https://shows.example/#access_token=private';
        if (play) {
          config['play']['referer'] = address;
        } else {
          config['headers'] = 'Referer: $address';
        }
        expect(() => SourceEntry.parse(rule), throwsA(isA<SourceFailure>()));
      }
    },
  );

  test(
    'POST without a JSON body keeps its method and supports root video selectors',
    () async {
      final reader = _site({
        'data': {'file': 'https://cdn.example/video.mp4'},
      });
      final rule = _rule();
      final play =
          rule['arguments']['searchConfig']['play'] as Map<String, dynamic>;
      play['request'] = {
        'method': 'POST',
        'url': 'https://api.shows.example/play?id={id}',
      };
      play['selectCandidates'] = '';
      play['selectVideoUrl'] = r'$.data.file';
      final library = await installed(reader, rule);
      addTearDown(library.dispose);
      final row = (await library.search([testName]).single).roads.single;
      final stream = await library.resolve(row, 1);
      expect(stream.m3u8Url, endsWith('video.mp4'));
      expect(reader.requests.last.postData, '');
      expect(reader.requests.last.uri.queryParameters['id'], '329');
    },
  );

  test(
    'single-URL JSON responses without a channel selector remain playable',
    () async {
      final reader = _site({'url': 'https://cdn.example/video.mp4'});
      final rule = _rule();
      final play =
          rule['arguments']['searchConfig']['play'] as Map<String, dynamic>;
      play.remove('selectCandidates');
      play.remove('selectCandidateChannel');
      final library = await installed(reader, rule);
      addTearDown(library.dispose);
      final row = (await library.search([testName]).single).roads.single;
      expect((await library.resolve(row, 1)).m3u8Url, endsWith('video.mp4'));
    },
  );
}
